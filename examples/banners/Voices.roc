import sound.Sound
import sound.Speakers
import Cue
import Sounds

## The sound of each cue, and of the answers that only the player hears who gives an order.
Voices :: [].{

	of : Cue -> Speakers.Say
	of = |cue| match cue {
		Volley(at) => Say(volley, At3(at))
		Clash(at) => Say(clash, At3(at))
		Broke(at) => Say(broke, At3(at))
		Rallied(at) => Say(rallied, At3(at))
		# A volley has one sound, not one for each musket.
		Shot(_) => Quiet
	}

	## The answer to an order, on the machine of the player who gives it.
	heard : Sound
	heard = Sound.of(Sounds.heard).vary(0.04).priority(220)

	## The answer to an order to attack.
	charge : Sound
	charge = Sound.of(Sounds.charge).vary(0.04).priority(220)
}

# The camera is 20 m to 170 m from the fight, so a sound is at its full strength up to 30 m.
volley : Sound
volley = Sound.of(Sounds.volley).vary(0.12).near(30).far(420).priority(160)

clash : Sound
clash = Sound.of(Sounds.clash).vary(0.2).near(20).far(220).priority(80)

broke : Sound
broke = Sound.of(Sounds.broke).vary(0.05).near(60).far(600).priority(200)

rallied : Sound
rallied = Sound.of(Sounds.rallied).vary(0.05).near(60).far(600).priority(200)
