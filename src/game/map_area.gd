class_name MapArea
extends Node
## One map: a rectangle of the shared world grid the player can stand in, the
## jobs that ground knows how to do, and the doors that join it to the maps
## next to it.
##
## A map owns layout and rules, nothing else. It draws its own ground, props and
## plants into the tile layers `GameWorld` owns, which is why it is a plain `Node`
## and not a drawing container: its own transform means nothing, because the Y-sort,
## the camera, the sky and the light pool are one system that cannot be split per
## place. What is per place is which cells exist, what stands on them, and which
## verbs a key press answers to there — and those are what live here, so a new map
## is a new layout and a new set of mechanics rather than another branch in the
## paddock's code.
##
## Two things about `GameWorld.map_areas` order are load-bearing and belong to this
## class's contract, not to a comment in one map: the first map registered is where
## a run starts (`GameWorld.start_map`), and the LAST map registered owns any cell
## an earlier map also claims. This build uses the second rule for the wood, which
## claims the strip the west fence opens onto, so the answer to "where am I" changes
## at the fence the player can see rather than somewhere inside the trees.
##
## `verbs` are names, not key codes: a map says what its ground is FOR, and `FarmWork`
## alone decides which key that is. A map that carried key codes would be a second
## source of truth about the controls, and the panel already reads one.
##
## `portals` are declared as a pair and `GameWorld._check_maps` requires the
## pairing: a door that leads one way only is a corridor, not a door. The key is the
## cell in THIS map the player stands on to use it; `at` is the cell in the map it
## leads to, which is the opening the player can see.

const VERB_SOW := "sow"
const VERB_WATER := "water"
const VERB_REAP := "reap"
const VERB_UPROOT := "uproot"
const VERB_GATHER := "gather"

var id := ""
var bounds := Rect2i()
var verbs: Array[String] = []
# The cell a run starts on. Every map declares one because every map may be the
# one a run starts in; `GameWorld._check_maps` asks that it has ground and is
# inside `bounds`, so a map that moved its buildings over its own spawn fails at
# build time instead of dropping the player into a wall.
var spawn := Vector2i.ZERO
var portals := {} # cell in this map -> {"to": map id, "at": cell in that map}


func author(world: GameWorld) -> void:
	# Overridden by every map. The base does nothing: a map that draws nothing
	# would be a rectangle with rules bolted to it, and the render would show a
	# place the player is told they are standing in and cannot find.
	pass


func join(from: Vector2i, other: String, at: Vector2i) -> void:
	# Declares one half of a door. The other map declares its own half, and the
	# frame checks both name cells inside the maps they belong to and that the
	# two halves point at each other.
	portals[from] = { "to": other, "at": at }


func portal_to(other: String) -> Vector2i:
	# The opening this map has towards another one. NO_CELL means "no door", which
	# is a real answer a message has to be able to give: two maps with no door
	# between them are two places, and the player is right to be told so.
	for from in portals:
		var portal: Dictionary = portals[from]
		if String(portal["to"]) == other:
			return Vector2i(portal["at"])
	# `Grid.NO_CELL` is the sentinel every part of this game uses for "no cell":
	# world cells are 0-based, so there is no cell value that could mean it.
	return Grid.NO_CELL


func accepts(verb: String) -> bool:
	# A map that does not name a job does not answer the key for it, whatever the
	# plant, the sky or the seed in the hand would otherwise allow.
	return verbs.has(verb)
