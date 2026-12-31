import lockstep.Lockstep
import net.Room
import net.Split
import Meadow

## What a page says about the room and the match, for the pages of all hosts.
Words :: [].{

	## What the player can do now, or why the match stands or ended.
	status : Meadow.MeadowKit -> Str
	status = |k| status_of(k)

	## The players of the room.
	seats : Meadow.MeadowKit -> Str
	seats = |k| seats_of(k)

	## The place in the match and how long the orders of this player waited, or where two worlds differ.
	report : Meadow.MeadowKit -> Str
	report = |k| report_of(k)

	## Whether the match waits for a seat for long.
	is_waiting : Meadow.MeadowKit -> Bool
	is_waiting = |k| waits(k)
}

waits : Meadow.MeadowKit -> Bool
waits = |k|
	k.world().line.look().seats.any(
		|s|
			match s.state {
				Away(_) => True
				Late(ms) => ms >= 5000
				_ => False
			},
	)

status_of : Meadow.MeadowKit -> Str
status_of = |k|
	match k.status {
		Loading(_) => "Loading"
		Failed(why) => why
		Ready => {
			look = k.world().line.look()
			if k.fault != "" {
				k.fault
			} else {
				match look.stage {
					Off => "Send your sheep over the meadow with a click."
					Joining => "Connecting to the relay"
					Lobby => "In the room. The match starts when all are ready."
					Started => "The match starts"
					Playing => playing(k, look)
					Over(why) => ended(why)
				}
			}
		}
	}

playing : Meadow.MeadowKit, Lockstep.View -> Str
playing = |k, look|
	match look.split {
		Searching => "The worlds differ. Looking for the difference."
		Found(_) => "The match stopped: the worlds of the players differ."
		Same =>
			match look.pause {
				PausedBy(seat) => "Paused by ${name_of(look, seat)}"
				Held => "Stopped"
				Runs => if (k.world().line.room().role() == Shows) "Replay" else "Click on the meadow to send your sheep. S: stay. P: pause."
			}
	}

name_of : Lockstep.View, U64 -> Str
name_of = |look, seat|
	match look.seats.find_first(|s| s.seat == seat) {
		Ok(s) => s.name
		Err(NotFound) => "seat ${seat.to_str()}"
	}

ended : Room.End -> Str
ended = |why|
	match why {
		Refused(reason) =>
			match reason {
				NoRoom => "There is no room of this name."
				NameTaken => "There is a room of this name already."
				Full => "The room is full."
				Shut => "The match in this room runs already."
				_ => "The relay refused: ${Str.inspect(reason)}"
			}
		LineLost => "The line to the relay is lost."
		Dropped => "The others went on without you."
		Quit => "You left."
		Ended => "The replay is over."
		_ => "The match is over."
	}

seats_of : Meadow.MeadowKit -> Str
seats_of = |k| {
	room = k.world().line.room()
	if stage_shows_seats(room.stage()) {
		Str.join_with(
			if (room.stage() == Lobby) room.look().map(|s| "${s.name}: ${if (!s.same_rules) "has another version" else if (s.ready) "ready" else "not ready"}") else k.world().line.look().seats.map(seat_text),
			", ",
		)
	} else {
		""
	}
}

stage_shows_seats : Room.Stage -> Bool
stage_shows_seats = |s|
	match s {
		Lobby => True
		Playing => True
		_ => False
	}

seat_text : Lockstep.SeatView -> Str
seat_text = |s|
	match s.state {
		Here => "${s.name}: here"
		Late(ms) => "${s.name}: waits ${(ms // 1000).to_str()} s"
		Away(ms) => "${s.name}: line lost for ${(ms // 1000).to_str()} s"
		Gone => "${s.name}: left, the sheep walk on their own"
	}

report_of : Meadow.MeadowKit -> Str
report_of = |k| {
	look = k.world().line.look()
	match (look.stage, look.split) {
		(Playing, Found(found)) => Split.tell(found)
		(Playing, _) => {
			place = if (k.world().line.room().role() == Shows) "turn ${look.turn.to_str()} of ${look.last_turn.to_str()}" else "turn ${look.turn.to_str()}"
			wait = k.world().view.wait
			if (wait.last_ms == 0) "${place}, an order waits ${look.delay_ms.to_str()} ms" else "${place}, the last order ran after ${wait.last_ms.to_str()} ms, the slowest after ${wait.most_ms.to_str()} ms"
		}
		_ => ""
	}
}
