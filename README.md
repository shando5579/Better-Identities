# Shando's Better Identities

A PAYDAY 3 mod that reworks two of the roles from Update 3.12, so one is all about stealth and the other is all about
hostages.

## Why I made this

I like the idea of roles, but the Professional and the Grifter didn't feel like they were about one thing. There was no
real hostage role, and there aren't a lot of good options for stealth. I also missed Jokers from PAYDAY 2.

So the Professional is now the thief, the Grifter is now the one who works with hostages, and Jokers are back.

## What it does

**Professional: the stealth thief**

- Perk, **Smooth Operator:** the first guard you kill won't trigger a radio call.
- Free skills: Hall Pass, Blend In and Beast Of Burden.

**Grifter: the hostage role**

- Perk, **Joker:** convert a SWAT who has surrendered and they fight for you. Hold C on them for half a second. It works
  on SWAT you've already tied up too, so you can take a hostage first and decide later. You can have 2 Jokers at a time.
- Free skills: Scare Tactics, Fast Negotiator and Stockholm Syndrome.

**Skill changes, for every role**

- **Scare Tactics:** you can have up to 3 SWAT hostages at a time instead of 1.
- **Human Shield:** SWAT and guards in front of you keep their distance and back away while you face them with a human
  shield. Special-type enemies will still close in on you.
- **Stockholm Syndrome** can be bought for 3 points, so you don't need the Grifter to use it.

The other roles are untouched.

**Play it solo or host a private lobby with friends who know you're using it.** The perks only work when you're solo or
hosting; they do nothing when you join someone else. These are real balance changes, so please don't bring them into
public lobbies.

## Install

1. Install [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) for PAYDAY 3 if you don't have it yet.
2. Download this repo (Code > Download ZIP) and copy the `ShandosBetterIdentities` folder into
   `PAYDAY3\Binaries\Win64\ue4ss\Mods`.
3. Start the game, open the roles screen and equip the Professional or the Grifter.

## How it was made

It's written in Lua on UE4SS and uses the game's own mechanics wherever it can: the free skills are the game's skills,
and Jokers are converted with the game's own conversion.

That conversion can't be started from Lua, so there's a small `joker.dll` that ends the surrender and starts it. It finds the game's code
by its shape when you load in, and if it doesn't look exactly as expected, it does nothing. The source is in the
`source` folder if you want to read it or build it yourself.

I built it with AI assistance (Claude). I came up with the roles, the perks and the balance, and tested each build in
game. The code and the research into the game's internals came out of that back and forth.

The Joker and Smooth Operator icons are redrawn from PAYDAY 2's skill icons, which are Starbreeze's art.

## Known limits

- Only SWAT can be converted, not guards, cops or specials.
- A game update can stop `joker.dll` from finding the game's conversion. When that happens Jokers stop working until I
  update the mod, and the rest keeps working.
