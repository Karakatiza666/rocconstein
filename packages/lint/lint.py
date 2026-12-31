#!/usr/bin/env python3
"""The traps of a game that `roc check` accepts and `roc test` does not show, most of them copies.

Usage: lint.py [PATH ..] | --self-test. A PATH is a file or a folder. Without one, the folder
`packages` of the current folder. Exit 1 if there is a finding. README.md has the rules.

The check reads the text, not the types. It reports a form only when the text shows that it
costs something, so it can miss a trap that goes through a value of another file. A comment
`# lint: ok, <why>` on the line of a finding, or on the line above, removes it.
"""
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

# The lexer of the hazard check, so that the two tools cannot read a file in two ways.
sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("roc_hazards", os.path.join(HERE, "../../tests/roc-hazards.py"))
hazards = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(hazards)

# Types that hold a list, so that a second reference to one makes its next change copy it.
CONTAINERS = {"Store", "List", "Sim", "Near", "Owners", "Events", "Cues", "Rewind", "Buffer", "Zone"}
# Methods that change a part of a `World` through a lens, the lens first.
LENS_CHANGES = {"over", "over_with", "update", "spawn", "spawn3", "spawn_n", "spawn_n3", "ask", "through", "through_out"}
# Methods that change a store, for the loops of the engine.
STORE_CHANGES = {"each", "each_out", "each_with", "update", "spawn", "spawn3", "sweep", "snapshot", "snapshot3"}
# Methods that only read a value, for rule L6. The methods of `Show` are reported after a chain too.
FRAME_READS = {"alpha", "size", "device", "debugs"}
READS = FRAME_READS | {"read", "len", "left", "stats"}
# Field types without a list. A field name that has such a type anywhere is not reported.
NUMBERS = {"U8", "U16", "U32", "U64", "U128", "I8", "I16", "I32", "I64", "I128", "F32", "F64", "Dec", "Bool", "Str"}
# The packages whose loops must not hold a store (rule L3).
ENGINE = ("packages/core/", "packages/game/")
OPEN = {"(": ")", "[": "]", "{": "}"}

FORMS = {
    "L1": "pass the part to the change as a value, `g.over_with(a, |w| w.b, |a1, b1| b1.fold(a1, ..))`, "
          "or make it a phase of its own (`Game.each`, `Game.each_out`)",
    "L2": "read numbers before the change (`n = g.read(|w| w.a.len())`), "
          "or give the part to the change with `over_with`",
}


class File:
    def __init__(self, path, text):
        self.path = path.replace(os.sep, "/")
        self.lines = text.split("\n")
        toks = hazards.lex(text)
        self.toks = [t for t, _, _ in toks]
        self.line = [l for _, l, _ in toks]
        self.col = [c for _, _, c in toks]
        self.lambdas = hazards.lambdas(toks)
        self.closing = {}
        self.parent = {}
        stack = []
        for i, t in enumerate(self.toks):
            if stack:
                self.parent[i] = stack[-1]
            if t in OPEN:
                stack.append(i)
            elif t in OPEN.values() and stack:
                self.closing[stack.pop()] = i
        self.tests = self._test_spans()

    def at(self, i):
        return self.toks[i] if 0 <= i < len(self.toks) else ""

    def allowed(self, line):
        near = self.lines[max(line - 2, 0):line]
        return any("# lint: ok" in text for text in near)

    def top_defs(self):
        """(name, first, last) token of each definition at the left margin."""
        starts = [i for i, c in enumerate(self.col)
                  if c == 1 and self.at(i) not in OPEN.values() and (not i or self.line[i - 1] != self.line[i])]
        for i, first in enumerate(starts):
            last = (starts[i + 1] if i + 1 < len(starts) else len(self.toks)) - 1
            yield self.toks[first], first, last

    def _test_spans(self):
        return [(first, last) for name, first, last in self.top_defs() if name == "expect"]

    def is_test(self, i):
        return any(a <= i <= b for a, b in self.tests)

    def block(self, i):
        """The last token of the innermost brace block or function around token `i`."""
        ends = [last for first, last in self.lambdas if first < i <= last]
        ends += [self.closing[o] for o in self.closing if self.toks[o] == "{" and o < i <= self.closing[o]]
        return min(ends, default=len(self.toks) - 1)


class Project:
    """The files that are read as one app or package: they share types, lenses and functions."""

    def __init__(self, files):
        self.files = files
        self.lenses = {}
        self.functions = {}
        fields = {}
        holds = {}
        for f in files:
            self._collect(f, fields, holds)
        # A type that has a container field, or names a container type, holds one too.
        containers = set(CONTAINERS)
        while True:
            more = {name for name, heads in holds.items() if heads & containers and name not in containers}
            if not more:
                break
            containers |= more
        self.containers = {name for name, heads in fields.items() if heads & containers and not heads & NUMBERS}

    def _collect(self, f, fields, holds):
        toks = f.toks
        for name, first, last in f.top_defs():
            if name[0].isupper():
                span = toks[first + 1:last + 1]
                holds.setdefault(name, set()).update(t for t in span if t[0].isupper())
        for i, t in enumerate(toks):
            # `name : Type` in a record type, and `name: Type.make(..)` in a record value.
            if f.at(i + 1) == ":" and t[0].islower() and f.at(i + 2)[:1].isupper():
                fields.setdefault(t, set()).add(_type_head(f, i + 2))
            if f.at(i + 1) == "=" and f.at(i + 2) in ("|", "||"):
                span = next(((a, b) for a, b in f.lambdas if a == i + 2), None)
                if span:
                    self.functions.setdefault(t, []).append((f, span))
                    self._lens(f, t, span)

    def _lens(self, f, name, span):
        """A lens `|w, b, g| .. g(w.path, b) ..`: remember the field path that `name` changes."""
        first, last = span
        params = _params(f, first)
        if len(params) != 3:
            return
        record, value, apply = params
        for i in range(first, last):
            if f.at(i) == apply and f.at(i + 1) == "(" and f.at(i + 2) == record:
                path, end = _path(f, i + 2)
                if path and f.at(end) == ",":
                    self.lenses[name] = path
                    return

    def holds_container(self, path):
        return not path or path[-1] in self.containers


def _type_head(f, i):
    """The type name at `i`, without a module prefix."""
    while f.at(i + 1) == "." and f.at(i + 2)[:1].isupper():
        i += 2
    return f.at(i)


def _params(f, first):
    if f.at(first) == "||":
        return []
    close = hazards.params_end([(t, 0, 0) for t in f.toks[first:first + 40]], 0)
    if close is None:
        return []
    params, depth = [], 0
    for i in range(first + 1, first + close):
        t = f.toks[i]
        depth += (t in OPEN) - (t in OPEN.values())
        if depth == 0 and f.at(i - 1) in ("|", ",") and t not in OPEN:
            params.append(t)
    return params


def _path(f, i):
    """For `w.a.b` at `i`: the fields ("a", "b") and the index after them."""
    path = []
    i += 1
    while f.at(i) == "." and f.at(i + 1)[:1].islower() and f.at(i + 2) != "(":
        path.append(f.at(i + 1))
        i += 2
    return tuple(path), i


def _read_call(f, i):
    """For `X.read(|w| body)` with `X` at `i`: (the fields that the answer keeps, the index after)."""
    if not (f.at(i + 1) == "." and f.at(i + 2) == "read" and f.at(i + 3) == "(" and f.at(i + 4) == "|"
            and f.at(i + 6) == "|"):
        return None
    record = f.at(i + 5)
    end = f.closing.get(i + 3)
    if end is None:
        return None
    body = list(range(i + 7, end))
    kept = []
    starts = [j for j in body if f.at(j) == record and f.at(j - 1) != "."
              and f.at(j - 1) in ("|", "{", "(", "[", ",", ":")]
    for j in starts:
        path, after = _path(f, j)
        # A bare path: not a method call and not an operand, so the answer holds the part itself.
        if f.at(after) in (")", "}", "]", ",", "") or after == end:
            kept.append(path)
    return kept, end + 1


def _change_at(f, i):
    """For `X.over(..)` and the like with `.` at `i + 1`: (method, open, close)."""
    if f.at(i + 1) != "." or f.at(i + 3) != "(":
        return None
    method = f.at(i + 2)
    if method not in LENS_CHANGES and method != "edit":
        return None
    close = f.closing.get(i + 3)
    return None if close is None else (method, i + 3, close)


def _edit_fields(f, open_, close):
    """The fields that `edit(|w| { ..w, a: x, b })` writes, or None for another form."""
    if not (f.at(open_ + 1) == "|" and f.at(open_ + 3) == "|" and f.at(open_ + 4) == "{"):
        return None
    brace = open_ + 4
    end = f.closing.get(brace, close)
    fields = {}
    for i in range(brace + 1, end):
        if f.parent.get(i) == brace and f.at(i - 1) == "," and f.at(i)[:1].islower():
            fields[f.at(i)] = i
    return fields


def _changes(project, f, first, last, names, seen=frozenset()):
    """The field paths that the calls between `first` and `last` change in a world in `names`.

    A change through a lens that the project does not show gives ("?",): it changes something.
    A function of the project that gets the world is followed.
    """
    changed = []
    for i in range(first, last + 1):
        if f.at(i) in names:
            call = _change_at(f, i)
            if call:
                method, open_, close = call
                if method == "edit":
                    fields = _edit_fields(f, open_, close) or {}
                    changed += [(n,) for n in fields if n in project.containers]
                else:
                    changed.append(project.lenses.get(f.at(open_ + 1), ("?",)))
        name = f.at(i)
        if name in project.functions and f.at(i + 1) == "(" and name not in seen and f.at(i - 1) != ".":
            args = range(i + 2, f.closing.get(i + 1, i + 2))
            if any(f.at(a) in names for a in args):
                for other, (a, b) in project.functions[name]:
                    params = _params(other, a)
                    changed += _changes(project, other, a, b, set(params), seen | {name})
    return changed


def _derived(f, name, first, last):
    """`name` and every name bound to an expression that starts with one of them."""
    names = {name}
    for i in range(first, last):
        if f.at(i + 1) == "=" and f.at(i + 2) in names:
            names.add(f.at(i))
        if f.at(i) == "var" and f.at(i + 2) == "=" and f.at(i + 3) in names:
            names.add(f.at(i + 1))
    return names


def _bindings(f):
    """(name, index, world, kept paths) of each `name = world.read(..)` that keeps a container."""
    for i, t in enumerate(f.toks):
        if f.at(i + 1) == "=" and t[0].islower() and f.at(i - 1) != ".":
            read = _read_call(f, i + 2)
            if read:
                yield t, i, f.at(i + 2), read[0]


def _overlap(a, b):
    return a[:len(b)] == b or b[:len(a)] == a


def _world_loops(project, f):
    """Rule L1: (line, part, world) of each fold or loop over a part of a world, with that world
    as the state, whose body changes a store or a list."""
    kept = [(name, i, world, [p for p in paths if project.holds_container(p)])
            for name, i, world, paths in _bindings(f)]

    def source(i):
        """The world and the part that the expression ending before token `i` reads."""
        if f.at(i - 1) == ")":
            open_ = f.parent.get(i - 1)
            if open_ is not None and f.at(open_ - 1) == "read":
                read = _read_call(f, open_ - 3)
                if read:
                    paths = [p for p in read[0] if project.holds_container(p)]
                    return (f.at(open_ - 3), paths) if paths else None
            return None
        if f.at(i - 2) == ".":
            return None
        # The last binding of the name before `i` whose block holds `i`.
        for name, binding, world, paths in reversed(kept):
            if name == f.at(i - 1) and binding < i <= f.block(binding):
                return (world, paths) if paths else None
        return None

    for i, t in enumerate(f.toks):
        if t in ("fold", "fold_with_index") and f.at(i - 1) == "." and f.at(i + 1) == "(":
            found = source(i - 1)
            if not found:
                continue
            world, paths = found
            close = f.closing.get(i + 1, i + 1)
            start = f.at(i + 2)
            names = _derived(f, world, _def_start(f, i), i)
            if start not in names:
                continue
            body = i + 3
            while body < close and f.at(body) != "," :
                body += 1
            body += 1
            state = set(names)
            if f.at(body) in ("|", "||"):
                params = _params(f, body)
                state |= set(params[:1])
                state = _derived_in(f, state, body, close)
                changed = _changes(project, f, body, close, state)
            else:
                changed = []
                for other, (a, b) in project.functions.get(f.at(body), []):
                    changed += _changes(project, other, a, b, set(_params(other, a)[:1]), frozenset([f.at(body)]))
            if changed:
                yield f.line[i], ".".join(paths[0]), "fold"
        if t == "for" and f.at(i + 2) == "in":
            j = i + 3
            while j < len(f.toks) and f.at(j) != "{":
                j = f.closing.get(j, j) + 1
            found = source(j)
            if not found:
                continue
            world, paths = found
            end = f.closing.get(j, j)
            state = _derived(f, world, _def_start(f, i), end)
            if _changes(project, f, j, end, state):
                yield f.line[i], ".".join(paths[0]), "loop"


def _derived_in(f, names, first, last):
    for name in list(names):
        names |= _derived(f, name, first, last)
    return names


def _def_start(f, i):
    return max((first for first, last in f.lambdas if first < i <= last), default=0)


def _other_branch(f, i, k):
    """Whether token `k` is in another branch of an `if` or `match` than token `i`, so that no
    step runs both."""
    outer = []
    open_ = f.parent.get(i)
    while open_ is not None:
        outer.append(open_)
        open_ = f.parent.get(open_)
    for j in range(i + 1, k):
        if f.at(j) == "=>" and f.parent.get(j) in outer and _is_match(f, f.parent[j]) \
                and k < f.closing.get(f.parent[j], k):
            return True
        if f.at(j) == "else" and (f.parent.get(j) in outer or f.parent.get(j) is None):
            # The `if` of this `else` is before `i`, so `i` is in an earlier branch.
            depth = 0
            for start in range(j - 1, -1, -1):
                if f.parent.get(start) != f.parent.get(j):
                    continue
                if f.at(start) == "else" and f.at(start + 1) != "if":
                    depth += 1
                if f.at(start) == "if" and f.at(start - 1) != "else":
                    if depth == 0:
                        if start < i and _in_branch(f, j, k):
                            return True
                        break
                    depth -= 1
    return False


def _in_branch(f, else_, k):
    if f.at(else_ + 1) == "{":
        return k < f.closing.get(else_ + 1, k)
    return f.line[k] == f.line[else_]


def _is_match(f, brace):
    start = brace - 1
    while start >= 0 and f.line[start] == f.line[brace]:
        if f.at(start) == "match":
            return True
        start -= 1
    return False


def _kept_reads(project, f, reported):
    """Rule L2: (line, part, why) of each part of a world that is still held when it changes."""
    for name, i, world, paths in _bindings(f):
        paths = [p for p in paths if project.holds_container(p)]
        if not paths:
            continue
        end = f.block(i)
        names = _derived_in(f, {world}, _def_start(f, i), end)
        for j in range(i + 3, end):
            if f.at(j) not in names or not _change_at(f, j):
                continue
            _, _, close = _change_at(f, j)
            # The arguments of the change can name the world of the callback by another name.
            changed = _changes(project, f, j, close, names)
            hit = next((p for c in changed for p in paths if c != ("?",) and _overlap(p, c)), None)
            if hit is None:
                continue
            used = next((k for k in range(j + 4, end + 1) if f.at(k) == name and f.at(k - 1) != "."
                         and f.at(k + 1) not in ("=", ":") and not _other_branch(f, j, k)), None)
            if used is not None:
                if f.line[j] not in reported:
                    yield f.line[j], ".".join(hit), f"`{name}` (line {f.line[i]}) still holds it"
                break
    for j, t in enumerate(f.toks):
        call = _change_at(f, j)
        if not call:
            continue
        method, open_, close = call
        if method == "edit":
            yield from _second_references(project, f, open_, close)
            continue
        lens = project.lenses.get(f.at(open_ + 1))
        if lens is None:
            continue
        # A read of the part that changes, in the arguments of the change.
        for k in range(open_ + 1, close):
            read = _read_call(f, k)
            if read and f.at(k) == t and any(p and _overlap(p, lens) and project.holds_container(p) for p in read[0]):
                yield f.line[j], ".".join(lens), "the arguments of the change read the same part"
        # `over_with(lens, |w| w.same, ..)`.
        if method == "over_with":
            k = open_ + 3
            if f.at(k) == "|" and f.at(k + 2) == "|":
                path, _ = _path(f, k + 3)
                if path and _overlap(path, lens) and project.holds_container(path):
                    yield f.line[j], ".".join(lens), "`over_with` reads the part that it changes"


def _second_references(project, f, open_, close):
    """`edit(|w| { ..w, b: w.a })`: two fields then hold one list."""
    fields = _edit_fields(f, open_, close)
    if fields is None:
        return
    record = f.at(open_ + 2)
    for name, i in fields.items():
        if f.at(i + 1) != ":" or f.at(i + 2) != record:
            continue
        path, after = _path(f, i + 2)
        if path and f.at(after) in (",", "}") and path != (name,) and project.holds_container(path) \
                and path[0] not in fields:
            yield f.line[i], ".".join(path), f"the field `{name}` gets the same list"


def _engine_loops(f):
    """Rule L3: (line, what) of each `for` of the engine that can hold a store or a field."""
    if not any(part in "/" + f.path for part in ENGINE):
        return
    tests = _test_only(f)
    for i, t in enumerate(f.toks):
        if t != "for" or f.at(i + 2) != "in" or any(a <= i <= b for a, b in tests):
            continue
        j = i + 3
        path, after = _path(f, j)
        # A spec is a top-level constant, so no step changes its lists.
        if path and f.at(after) == "{" and f.at(j) != "spec":
            yield f.line[i], f"`for` over the field `{f.at(j)}.{'.'.join(path)}` keeps that list in use after the loop"
        while j < len(f.toks) and f.at(j) != "{":
            j = f.closing.get(j, j) + 1
        for k in range(j, f.closing.get(j, j)):
            if f.at(k).startswith("$") and f.at(k + 1) == "=" and f.at(k + 2) == f.at(k) \
                    and f.at(k + 3) == "." and f.at(k + 4) in STORE_CHANGES:
                yield f.line[k], f"a `for` loop carries the store `{f.at(k)}`"


def _test_only(f):
    """The token spans of `expect` blocks and of private functions that only tests call."""
    defs = list(f.top_defs())
    tests = list(f.tests)
    private = {name: (first, last) for name, first, last in defs if name[0].islower() and name != "expect"}
    test_names = set()
    while True:
        spans = tests + [private[n] for n in test_names]
        added = set()
        for name, (first, last) in private.items():
            uses = [i for i, t in enumerate(f.toks) if t == name and not first <= i <= last and f.at(i - 1) != "."]
            if name not in test_names and uses and all(any(a <= i <= b for a, b in spans) for i in uses):
                added.add(name)
        if not added:
            return spans
        test_names |= added


def _empty_concats(f):
    """Rule L4: the line of each `concat` onto a list that was just emptied or made."""
    empty = {}
    for i, t in enumerate(f.toks):
        emptied = t == "clear" and f.at(i - 1) == "."
        made = t == "with_capacity" and f.at(i - 1) == "." and f.at(i - 2) == "List"
        if (emptied or made) and f.at(i + 1) == "(":
            end = f.closing.get(i + 1, i + 1)
            if f.at(end + 1) == "." and f.at(end + 2) == "concat":
                yield f.line[end + 2]
            start = i
            while start > 0 and f.at(start - 1) != "=":
                start -= 1
                if f.line[start] != f.line[i]:
                    break
            if f.at(start - 1) == "=" and f.at(end + 1) != "." and f.at(start - 2)[:1].islower():
                empty[f.at(start - 2)] = (start - 2, end)
    for name, (binding, end) in empty.items():
        for i in range(end + 1, f.block(binding) + 1):
            if f.at(i) == name and f.at(i - 1) != ".":
                if f.at(i + 1) == "." and f.at(i + 2) == "concat":
                    yield f.line[i]
                break


def _rereads(f):
    """Rule L6: (line, name, read) of each value that a method chain starts with and that is read
    again, in a later call of the chain or, for the reads of a `Show`, after it."""
    for i, name in enumerate(f.toks):
        if not (name[:1].islower() or name[:1] == "$") or f.at(i - 1) == "." \
                or f.at(i + 1) != "." or f.at(i + 3) != "(" or i + 3 not in f.closing:
            continue
        end, calls, hits = f.closing[i + 3], 1, []
        while f.at(end + 1) == "." and f.at(end + 3) == "(" and end + 3 in f.closing:
            open_, end, calls = end + 3, f.closing[end + 3], calls + 1
            hits += _reads_of(f, name, open_ + 1, end, READS)
        if calls > 1 and not hits and f.at(i - 1) == "=" and f.at(i - 2) != name:
            hits = _reads_of(f, name, end + 1, f.block(i) + 1, FRAME_READS)
        for k in hits:
            yield f.line[k], name, f.at(k + 2)


def _reads_of(f, name, first, last, reads):
    """The tokens `name` of `name.read(..)` in [first, last), for the reads in `reads`."""
    # A function there with a parameter of this name reads another value.
    if any(first <= a < last and name in _params(f, a) for a, _ in f.lambdas):
        return []
    return [k for k in range(first, last)
            if f.at(k) == name and f.at(k - 1) != "." and f.at(k + 1) == "." and f.at(k + 2) in reads and f.at(k + 3) == "("]


def _held_pairs(f):
    """Rule L9: (line, list) of each `match` on two or more reads of one list, in a function that
    also has a `return`."""
    for i, t in enumerate(f.toks):
        if t != "match" or f.at(i + 1) != "(" or i + 1 not in f.closing:
            continue
        around = [(a, b) for a, b in f.lambdas if a < i <= b]
        if not around:
            continue
        first, last = max(around)
        # A function with `!` in its name is one of the set-up functions that run once.
        if f.at(first - 1) == "=" and f.at(first - 2).endswith("!"):
            continue
        if "return" not in f.toks[first:last + 1]:
            continue
        reads = []
        start = j = i + 2
        while j <= f.closing[i + 1]:
            if j == f.closing[i + 1] or f.at(j) == ",":
                k = start
                while k < j and not (f.at(k) == "." and f.at(k + 1) == "get" and f.at(k + 2) == "("):
                    k += 1
                if k < j:
                    reads.append("".join(f.toks[start:k]))
                start = j + 1
            j = f.closing.get(j, j) + 1
        for name in sorted({r for r in reads if reads.count(r) > 1}):
            yield f.line[i], name


def _named_specs(f):
    """Rule L7: (line, call, spec) of each turn of `Kit` that names a spec of the top level."""
    tops = {name for name, _, _ in f.top_defs()}
    for i, t in enumerate(f.toks):
        if t != "Kit" or f.at(i + 1) != "." or f.at(i + 2) not in ("turn", "step", "show") or f.at(i + 3) != "(":
            continue
        name = f.at(i + 4)
        if name[:1].isupper() and f.at(i + 5) == "." and f.at(i + 7) == ",":
            name += "." + f.at(i + 6)
        elif name not in tops or f.at(i + 5) != "," or any(a <= i <= b and name in _params(f, a) for a, b in f.lambdas):
            continue
        yield f.line[i], f"Kit.{f.at(i + 2)}", name


def _record_types(files):
    """What a file finds under the name of a record type: (number of its fields that hold a list, its number
    fields). Two files can have a type of one name, and then each uses its own."""
    bodies = {}
    for f in files:
        for name, first, last in f.top_defs():
            if name[0].isupper() and f.at(first + 1) in (":", ":=", "::") and f.at(first + 2) == "{":
                fields = {f.at(i): _type_head(f, i + 2) for i in range(first + 3, f.closing.get(first + 2, last))
                          if f.at(i + 1) == ":" and f.parent.get(i) == first + 2}
                bodies.setdefault(name, {})[f] = fields

    def fields_of(f, name):
        known = bodies.get(name, {})
        return known.get(f) or next(iter(known.values()), None)

    def lists(f, name, seen):
        fields = None if name in seen else fields_of(f, name)
        if fields is None:
            return int(name in CONTAINERS)
        return sum(lists(f, t, seen | {name}) for t in fields.values())

    def look(f, name):
        fields = fields_of(f, name) or {}
        return lists(f, name, frozenset()), {field for field, head in fields.items() if head in NUMBERS}

    return look


def _argument_types(f, name):
    """The type name of each argument in the annotation of `name`, "" for one that is no name."""
    for i, t in enumerate(f.toks):
        if t != name or f.at(i + 1) != ":" or f.col[i] != 1:
            continue
        types, depth, start = [], 0, i + 2
        for j in range(i + 2, len(f.toks)):
            t = f.toks[j]
            if depth == 0 and t in (",", "->", "=>"):
                types.append(_type_head(f, start) if f.at(start)[:1].isupper() else "")
                start = j + 1
                if t != ",":
                    return types
            depth += (t in OPEN) - (t in OPEN.values())
    return []


def _runs_for_each(files, name):
    """Whether a function or a loop body inside a function calls `name`: then it runs for each item."""
    for f in files:
        loops = [(i, f.block(i)) for i, t in enumerate(f.toks) if t in ("for", "while")]
        for i, t in enumerate(f.toks):
            if t != name or f.at(i + 1) != "(" or f.is_test(i):
                continue
            around = [a for a, b in f.lambdas if a < i <= b]
            in_argument = any(f.at(a - 1) in ("(", ",") for a in around)
            if in_argument or any(a < i <= b for a, b in loops):
                return True
    return False


def _statement_end(f, first, last):
    """The last token before `last` of the statement that starts at `first`: the next one starts at its margin."""
    for i in range(first + 1, last + 1):
        if f.line[i] != f.line[i - 1] and f.col[i] <= f.col[first] and f.at(i) not in OPEN.values():
            return i - 1
    return last


def _captured_records(files):
    """Rule L10: (file, line, closure, record, lists) of each closure with a name that reads only
    numbers of a record with two or more lists, in a function that runs for each item."""
    types = _record_types(files)
    for f in files:
        for name, first, last in f.top_defs():
            span = next(((a, b) for a, b in f.lambdas if a == first + 2), None)
            if span is None or f.at(first + 1) != "=" or not name[0].islower():
                continue
            for record, kind in zip(_params(f, span[0]), _argument_types(f, name)):
                lists, numbers = types(f, kind)
                if lists < 2:
                    continue
                for a, b in f.lambdas:
                    if not (span[0] < a <= span[1] and f.at(a - 1) == "=" and f.at(a - 2)[:1].islower()):
                        continue
                    uses = [i for i in range(a, _statement_end(f, a - 2, b) + 1) if f.at(i) == record and f.at(i - 1) != "."]
                    reads = all(f.at(i + 1) == "." and f.at(i + 2) in numbers for i in uses)
                    if uses and reads and _runs_for_each(files, name):
                        yield f, f.line[a], f.at(a - 2), record, lists


def _idle_bodies(project):
    """Rule L5: an app with entities that have bodies, and neither phase that connects them."""
    used = set()
    bodies = None
    spec = False
    for f in project.files:
        for i, t in enumerate(f.toks):
            if t == "Bodies" and f.at(i + 1) == ".":
                used.add(f.at(i + 2))
            if t == "Link" and f.at(i + 1) == ".":
                used.add("Link")
            if t == "with_body" and f.at(i + 1) == ":" and not f.is_test(i):
                bodies = bodies or (f, f.line[i])
            if t == "phases" and f.at(i + 1) == ":":
                spec = True
    if bodies and spec and not used & {"follow", "drive", "pair", "Link"}:
        yield bodies


def _thing_definitions(f):
    """(name, first, end) of the body of each definition of a module that gives a thing, such as
    `hut : F32 -> Thing(Kind)`."""
    for i, name in enumerate(f.toks):
        if not name[:1].islower() or f.at(i + 1) != ":" or (i and f.line[i - 1] == f.line[i]) or f.is_test(i):
            continue
        # At the top of the file, or in the body of its module, `Name :: [].{ .. }`.
        owner = f.parent.get(i)
        if owner is not None and not (f.at(owner) == "{" and f.at(owner - 1) == "."):
            continue
        result, j = i + 2, i + 2
        while j < len(f.toks) and f.line[j] == f.line[i]:
            if f.at(j) == "->":
                result = j + 1
            j = f.closing.get(j, j) + 1
        if f.at(result) != "Thing" or f.at(result + 1) != "(" or f.at(j) != name or f.at(j + 1) != "=":
            continue
        end = j + 2
        while end < len(f.toks) and (f.line[end] == f.line[j] or f.col[end] > f.col[j]):
            end += 1
        yield name, j + 2, end


def _placed(f, first, end, prefabs):
    """Whether the definition in [first, end) gives its outer thing a place."""
    if f.at(first) == "|":
        first += 1
        while first < end and f.at(first) != "|":
            first = f.closing.get(first, first) + 1
    # The first chain of the body makes the outer thing. A block adds its items to it later.
    for i in range(first, end):
        if f.at(i) == "Thing" and f.at(i + 1) == ".":
            placed, after = False, i + 2
        elif f.at(i) in prefabs:
            placed, after = True, i
        else:
            continue
        for method, _, _ in _chain(f, after):
            # The group that `copies` makes has no place.
            placed = method == "at" or (placed and method != "copies")
        return placed
    return False


def _placed_prefabs(files):
    definitions = [(f, *found) for f in files for found in _thing_definitions(f)]
    placed = set()
    while True:
        more = {name for f, name, first, end in definitions if name not in placed and _placed(f, first, end, placed)}
        if not more:
            return placed
        placed |= more


def _chain(f, i):
    """(method, index, closing) of each method call after the name or call at `i`."""
    end = f.closing.get(i + 1, i) if f.at(i + 1) == "(" else i
    while f.at(end + 1) == "." and f.at(end + 3) == "(" and end + 3 in f.closing:
        yield f.at(end + 2), end + 2, f.closing[end + 3]
        end = f.closing[end + 3]


def _early_turns(f, prefabs):
    """Rule L8: (line, prefab) of each chain that calls `turn` on a prefab before `at`."""
    for i, name in enumerate(f.toks):
        if name not in prefabs or f.at(i + 1) in (":", "="):
            continue
        # `Props.hut` is a prefab of another file. `t.hut` is a field, and `Thing.wall` one thing.
        if f.at(i - 1) == "." and (not f.at(i - 2)[:1].isupper() or f.at(i - 2) == "Thing"):
            continue
        if any(a < i <= b and name in _params(f, a) for a, b in f.lambdas):
            continue
        turn = None
        for method, k, _ in _chain(f, i):
            if method == "turn" and turn is None:
                turn = k
            if method == "at" and turn is not None:
                yield f.line[turn], name
                break


def check_project(files):
    """(path, line, rule, message) of each finding."""
    project = Project(files)
    found = []

    def report(f, line, rule, message):
        in_test = any(f.line[a] <= line <= f.line[min(b, len(f.line) - 1)] for a, b in f.tests)
        if not in_test and not f.allowed(line):
            found.append((f.path, line, rule, message))

    for f in files:
        folds = list(_world_loops(project, f))
        for line, part, kind in folds:
            report(f, line, "L1", f"this {kind} goes over `{part}`, which it read out of the World, and changes "
                                  f"a store: each step copies a whole list. Write: {FORMS['L1']}")
        for line, part, why in _kept_reads(project, f, {line for line, _, _ in folds}):
            report(f, line, "L2", f"{f'`{part}`' if part else 'the user record'} changes while {why}: each step copies the whole list. "
                                  f"Write: {FORMS['L2']}")
        for line, what in _engine_loops(f):
            report(f, line, "L3", f"{what}: with --opt=speed the next change can copy it. "
                                  "Write a `while` loop or a recursion, and take the list out of the record first")
        for line in _empty_concats(f):
            report(f, line, "L4", "`concat` onto an empty list gives the other list and drops the room: it allocates "
                                  "again, and in a buffer that each turn reuses both lists allocate in every turn. "
                                  "Write: append one item first, or append all of them "
                                  "(`for x in more { buf = buf.append(x) }` in a function of its own)")
    for f in files:
        for line, name, read in _rereads(f):
            report(f, line, "L6", f"a method chain starts with `{name}`, and `{name}.{read}(..)` reads it again: "
                                  f"`{name}` still holds its lists while the chain changes them, so each turn copies them. "
                                  f"Write: bind the value of `{name}.{read}(..)` to a name on a line before the chain")
    for f in files:
        for line, call, spec in _named_specs(f):
            report(f, line, "L7", f"`{call}` names the spec `{spec}`: each turn makes the lists of its `game` again, "
                                  "3 more allocations. Write: `Kit.loop`, with a field of the spec for what the turn adds")
    for f in files:
        for line, name in _held_pairs(f):
            report(f, line, "L9", f"a `match` on two reads of `{name}` in a function that has a `return`: `{name}` "
                                  "can stay held to the end of the function, and then a later change copies it. "
                                  "Write one `match` for each read, one inside the other")
    for f, line, closure, record, lists in _captured_records(files):
        report(f, line, "L10", f"the closure `{closure}` holds the record `{record}` for its numbers, and the record has {lists} lists: "
                               "each call counts the references of all of them, 7 to 30 ns for each item. "
                               f"Write: bind the numbers to names before `{closure}` (`seed = {record}.seed`)")
    prefabs = _placed_prefabs(files)
    for f in files:
        for line, name in _early_turns(f, prefabs):
            report(f, line, "L8", f"`turn` before `at` on the prefab `{name}`: a place that the definition of `{name}` gave "
                                  f"does not turn with the new place. Write `at` first: `{name}.at(x, y, z).turn(axis, angle)`")
    for f, line in _idle_bodies(project):
        report(f, line, "L5", "the entities have bodies, and the app has none of `Bodies.pair`, `Bodies.follow` and `Bodies.drive`: "
                              "they stand still with no message. Write: `phases: Bodies.phases(sim, touch, "
                              "[Bodies.pair(name, store, sim)], [..the rules..])`, or `Bodies.follow(name, store, sim)` "
                              "before the rules and `Bodies.drive(name, store, sim)` after them")
    return sorted(set(found))


def roc_files(paths):
    for path in paths:
        if os.path.isfile(path):
            yield path
            continue
        for folder, names, files in os.walk(path):
            names[:] = sorted(n for n in names if not n.startswith(".") and n != "targets")
            yield from (os.path.join(folder, n) for n in sorted(files) if n.endswith((".roc", ".boink")))


def group(paths):
    """The files of each project: a folder with an app or a package, and the folders below it."""
    texts = {}
    for path in paths:
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
        if path.endswith(".boink"):
            # Only the script blocks are Roc; blank the rest so line numbers stay.
            keep = [m.span(1) for m in re.finditer(r"^<script[^>]*>(.*?)^</script>", text, re.M | re.S)]
            text = "".join(c if c == "\n" or any(a <= i < b for a, b in keep) else " " for i, c in enumerate(text))
        texts[path] = text
    roots = {os.path.dirname(p) for p, text in texts.items()
             if os.path.basename(p) == "main.roc" or re.search(r"^app\s*\[", text, re.M)}
    groups = {}
    for path, text in texts.items():
        folder = os.path.dirname(path)
        root = folder
        while root not in roots and os.path.dirname(root) != root:
            root = os.path.dirname(root)
        groups.setdefault(root if root in roots else folder, []).append(File(path, text))
    return groups.values()


def check(paths):
    return [finding for files in group(list(roc_files(paths))) for finding in check_project(files)]


def main(args):
    if args == ["--self-test"]:
        import self_test
        return self_test.run()
    paths = args or ["packages"]
    missing = [p for p in paths if not os.path.exists(p)]
    if missing:
        sys.exit(f"lint: no such file or folder: {' '.join(missing)}")
    found = check(paths)
    for path, line, rule, message in found:
        print(f"{path}:{line}: {rule}: {message}")
    print(f"lint: {len(found)} findings in {len(list(roc_files(paths)))} files")
    return 1 if found else 0


if __name__ == "__main__":
    sys.path.insert(0, HERE)
    sys.exit(main(sys.argv[1:]))
