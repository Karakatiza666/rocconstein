# relay

A small program that connects the players of a match (the packages `net`, `lockstep` and `snapshots`). One player starts it, or it runs on a server. It is one file with nothing to install, for Linux, macOS and Windows. `relay/build.sh OUT` builds it with Zig, and `relay/build.sh OUT all` builds it for all systems.

It knows no game. There are two kinds of rooms, and the maker of a room decides:

| | A room of equal seats (`Room.new`) | A room with an owner (`Room.with_owner`) |
| --- | --- | --- |
| Contract in the hello | 1 | 2 |
| For | `lockstep` | `snapshots` |
| Seats | 8 | 16 |
| Joining | until the match starts | at any time. The seat of a player who left is free again |
| Messages | each one has a number and goes to all seats | the same, and words to one seat |
| When the maker leaves | the others play on | the room ends |

A word goes from the owner to one other seat, or from a seat to the owner, and to nobody else. It has no number, and the room does not keep it. A word that waits for a slow line is replaced by the next one from the same seat. A client that asks for a room of the other kind gets a refusal that says so.

## Two laptops in one network

```sh
relay --lan --site build/web --key relay.key
```

1. The relay prints two addresses. Open the first one, `http://localhost:8787/`, on this machine.
2. The other player opens the second one, such as `https://192.168.1.5:8787/`.
3. The browser says that the connection is not private, because the relay made its certificate itself. Select "Advanced", then "Proceed" (Chrome, Edge) or "Accept the Risk" (Firefox). With `--key` the browser need not ask again after a restart.
4. Both players are in the lobby.

The `https` is necessary: over the network a browser gives a page no GPU without it. A firewall can ask once whether the relay may take connections.

Apps for the desktop and for Android are not pages. They connect to `ws://192.168.1.5:8787/relay`, with no certificate and no question.

## Players in other networks

The certificate of the relay encrypts, but nothing proves who the other end is. For the internet, put a program with a real certificate in front of it, such as Caddy or a tunnel of your choice, and name its address:

```sh
relay --site build/web --origin https://play.example.org
```

The program in front must send the requests with the host name `localhost`, because without `--lan` the relay takes only those.

## Options

| Option | Use |
| --- | --- |
| `--lan` | also for other machines of the network. Without it only this machine reaches the relay |
| `--port N` | the port. The default is 8787 |
| `--site DIR` | the files of a game for the web. Hidden files are not served |
| `--address IP` | an address of this machine for the certificate, when the relay does not find the right one. On Windows give it always |
| `--key FILE` | keep the key of the certificate. The file is made when it is missing. Anyone who has it can pretend to be this relay |
| `--origin URL` | a page of this address may use the relay. Pages of the relay itself may always |
| `--rooms N` | the most rooms. The default is 64 |

## Limits

| Limit | Value |
| --- | --- |
| Connections | 256 |
| Seats | 8 in a room, 16 in a room with an owner |
| A message | 16,000 bytes |
| What a seat may say | 40 messages and 16 kB in a second, after 120 messages and 64 kB at once. The owner of a room may say 16 kB for each seat in it. A seat that says more waits |
| A room | keeps its last 1 MB or 16,384 messages for lines that come back |
| A line that breaks | its seat stays for 30 s |
| A line that says nothing | ends after 15 s |
| A request | 8 kB, within 10 s |
| Windows | the relay cannot ask the system to send small messages at once, so an order can take longer. Prefer Linux or macOS |

It writes nothing to the disk but the key, and prints no address and no name of a player.

Rooms have no password. Anyone who reaches the relay and knows the name of a room can join it until the match starts, and a room with an owner at any time.

## Tests

`tests/relay/run.sh` runs the unit tests, then the program against WebSocket clients over `ws` and `wss`, broken requests and lines that say nothing.
