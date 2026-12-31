import net.Room
import round.Round
import snapshots.Snapshots
import Hunt

## What a page says about the room and the match, for the pages of all hosts.
Words :: [].{

	Stage : [Door, Lobby, Match, Waits]

	## Which part of the page shows.
	stage : Hunt.HuntKit -> Words.Stage
	stage = |k|
		match k.world().line.room().stage() {
			_ if k.status != Ready => Waits
			Off => Door
			Over(_) => Door
			Lobby => Lobby
			Playing => Match
			_ => Waits
		}

	## What the player can do now, or why the match ended.
	status : Hunt.HuntKit -> Str
	status = |k| status_of(k)

	## The players of the room, and in a match their points.
	seats : Hunt.HuntKit -> Str
	seats = |k| seats_of(k)

	## The line to the owner.
	report : Hunt.HuntKit -> Str
	report = |k| report_of(k)

	## The number of a role on a card.
	role : U32 -> Str
	role = |pick|
		match pick {
			1 => "a hunter"
			2 => "a hider"
			_ => "what the match needs"
		}
}

status_of : Hunt.HuntKit -> Str
status_of = |k|
	match k.status {
		Loading(_) => "Loading"
		Failed(why) => why
		Ready => {
			w = k.world()
			look = w.line.look()
			if k.fault != "" {
				k.fault
			} else {
				match look.stage {
					Off => "One of the crates is alive. Find it, or be it."
					Joining => "Connecting to the relay"
					Lobby => if (look.is_owner) "In the room. Start when you like: others can join at any time." else "In the room. The match starts when ${owner_name(look)} starts it."
					Started => "The match starts"
					Playing => playing(w.me.role, look)
					Over(why) => ended(why, look)
				}
			}
		}
	}

playing : Round.Role, Snapshots.View -> Str
playing = |role, look|
	if look.quiet_ms >= 2000 {
		"No word from ${owner_name(look)} for ${(look.quiet_ms // 1000).to_str()} s"
	} else {
		match role {
			Hunter => "You hunt. A shot at a hider gives 3 points, and one at a real prop costs 1."
			Hider => "You are a crate. Stand still when a hunter looks: Shift or the button of the shot holds the crate. Each 10 s give a point."
		}
	}

name_of : Snapshots.View, U64 -> Str
name_of = |look, seat|
	match look.seats.find_first(|s| s.seat == seat) {
		Ok(s) => s.name
		Err(NotFound) => if (seat >= Round.first_bot.to_u64()) "The computer" else "Player ${(seat + 1).to_str()}"
	}

owner_name : Snapshots.View -> Str
owner_name = |look| name_of(look, 0)

ended : Room.End, Snapshots.View -> Str
ended = |why, look|
	match why {
		Refused(reason) =>
			match reason {
				NoRoom => "There is no room of this name."
				NameTaken => "There is a room of this name already."
				Full => "The room is full."
				OtherContract => "This room or relay is for another kind of match, or another version of the game."
				_ => "The relay refused: ${Str.inspect(reason)}"
			}
		OwnerLeft => "${owner_name(look)} left. The match ran on their machine, so it is over for all. Make a new room to play on."
		OtherVersion => "${owner_name(look)} has another version of the game."
		LineLost => "The line to the relay is lost."
		Quit => "You left."
		_ => "The match is over."
	}

seats_of : Hunt.HuntKit -> Str
seats_of = |k| {
	w = k.world()
	look = w.line.look()
	match look.stage {
		Lobby => Str.join_with(look.seats.map(|s| "${s.name}: ${if (s.same_rules) Words.role(s.pick) else "has another version"}"), ", ")
		Playing => {
			board = w.board.fold([], |l, _, b| l.append({ seat: b.seat, role: b.role, points: b.points })).sort_by(|b| b.seat)
			Str.join_with(board.map(|b| "${name_of(look, b.seat.to_u64())}: ${if (b.role == Hunter) "hunter" else "hider"}, ${b.points.to_str()}${away(look, b.seat.to_u64())}"), " | ")
		}
		_ => ""
	}
}

away : Snapshots.View, U64 -> Str
away = |look, seat|
	match look.seats.find_first(|s| s.seat == seat) {
		Ok({ state: Away(ms), .. }) => ", line lost for ${(ms // 1000).to_str()} s"
		_ => ""
	}

report_of : Hunt.HuntKit -> Str
report_of = |k| {
	w = k.world()
	look = w.line.look()
	if look.stage != Playing {
		""
	} else if look.is_owner {
		if (w.line.room().role() == Net) "The match runs on this machine. When you leave, it is over for all." else ""
	} else {
		"The match runs on the machine of ${owner_name(look)}. You see the others ${look.behind_ms.to_str()} ms late, and your steps are there after ${look.trip_ms.to_str()} ms."
	}
}
