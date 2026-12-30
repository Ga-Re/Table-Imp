class_name LibTextures
extends RefCounted
## The seamless textures of the starter content: terrain, path strips, fill patterns and roofs. The pictures are those of the app
## (assets/textures, see MapTextures), copied into the workspace by LibStarter so that maps can be passed on with them.
##
## Tiling contract (stored in the item meta, see library/README.md):
##   terrain / pattern / roof : tileable in x and y, one tile covers `tile_cells` cells.
##   path                     : horizontally tileable strip; the image height is the path width
##                              (`path_width_cells` by default), one tile is `tile_cells` long.

## Stable id suffix (ids are "starter-" + id), picture below assets/textures, English name (translated at creation time),
## category, English tags, cells of a tile or width of a path.
const SPECS: Array = [
	{"id": "terrain-grass", "pic": "terrain/grass", "name": "Grass", "category": "terrain", "tags": ["Nature"], "cells": 5.0},
	{"id": "terrain-dirt", "pic": "terrain/dirt", "name": "Dirt", "category": "terrain", "tags": ["Nature"], "cells": 5.0},
	{"id": "terrain-sand", "pic": "terrain/sand", "name": "Sand", "category": "terrain", "tags": ["Nature"], "cells": 5.0},
	{"id": "terrain-stone", "pic": "terrain/stone", "name": "Rock", "category": "terrain", "tags": ["Stone"], "cells": 5.0},
	{"id": "terrain-snow", "pic": "terrain/snow", "name": "Snow", "category": "terrain", "tags": ["Nature"], "cells": 5.0},
	{"id": "terrain-water", "pic": "terrain/water", "name": "Water", "category": "terrain", "tags": ["Water"], "cells": 5.0},
	{"id": "terrain-wood", "pic": "pattern/wood_planks", "name": "Wooden floor", "category": "terrain", "tags": ["Wood", "Building"], "cells": 4.0},
	{"id": "terrain-cobble", "pic": "pattern/cobblestone", "name": "Cobblestone", "category": "terrain", "tags": ["Stone", "Building"], "cells": 4.0},
	{"id": "terrain-cave", "pic": "terrain/cave_floor", "name": "Cave floor", "category": "terrain", "tags": ["Stone", "Cave"], "cells": 5.0},
	{"id": "terrain-lava", "pic": "terrain/lava", "name": "Lava", "category": "terrain", "tags": ["Fire"], "cells": 5.0},
	{"id": "path-dirt-road", "pic": "path/dirt_road", "name": "Dirt road", "category": "path", "tags": ["Road"], "width": 1.0},
	{"id": "path-cobble-road", "pic": "path/cobble_road", "name": "Cobbled road", "category": "path", "tags": ["Road", "Stone"], "width": 1.0},
	{"id": "path-river", "pic": "path/river", "name": "River", "category": "path", "tags": ["Water"], "width": 2.0},
	{"id": "path-fence", "pic": "path/fence", "name": "Wooden fence", "category": "path", "tags": ["Wood"], "width": 0.5},
	{"id": "path-stone-wall", "pic": "wall/stone_wall", "name": "Stone wall", "category": "path", "tags": ["Stone", "Building"], "width": 0.5},
	{"id": "path-rope-bridge", "pic": "path/rope_bridge", "name": "Rope bridge", "category": "path", "tags": ["Wood"], "width": 1.0},
	{"id": "pattern-stone-tiles", "pic": "pattern/stone_tiles", "name": "Stone tiles", "category": "pattern", "tags": ["Stone", "Building"], "cells": 4.0},
	{"id": "pattern-planks", "pic": "pattern/wood_planks", "name": "Wood planks", "category": "pattern", "tags": ["Wood", "Building"], "cells": 4.0},
	{"id": "pattern-bricks", "pic": "pattern/bricks", "name": "Bricks", "category": "pattern", "tags": ["Stone", "Building"], "cells": 4.0},
	{"id": "pattern-checker", "pic": "pattern/checker", "name": "Checkerboard", "category": "pattern", "tags": ["Stone", "Building"], "cells": 4.0},
	{"id": "pattern-hex", "pic": "pattern/hex", "name": "Hex tiles", "category": "pattern", "tags": ["Stone", "Building"], "cells": 4.0},
	{"id": "roof-clay", "pic": "roof/roof_shingles", "name": "Clay roof tiles", "category": "roof", "tags": ["Building"], "cells": 4.0},
	{"id": "roof-thatch", "pic": "roof/roof_thatch", "name": "Thatched roof", "category": "roof", "tags": ["Building"], "cells": 4.0},
	# the first two floors there were
	{"id": "tex-stein", "pic": "pattern/stone_tiles", "name": "Stone floor", "category": "texture", "tags": ["Floor", "Stone"], "cells": 4.0},
	{"id": "tex-holz", "pic": "pattern/wood_planks", "name": "Floorboards", "category": "texture", "tags": ["Floor", "Wood"], "cells": 4.0},
]

## English label of the tag every item of a category gets (translated at creation time).
const CATEGORY_TAGS := {"terrain": "Terrain", "path": "Path", "pattern": "Pattern", "roof": "Roof", "texture": "Floor"}


static func file(spec: Dictionary) -> String:
	return AppAssets.at("textures").path_join(str(spec["pic"]) + ".webp")


## Item meta the map editor needs for one spec (merged into the image meta by LibStarter).
static func meta_for(spec: Dictionary, size: Vector2i) -> Dictionary:
	if str(spec["category"]) == "path":
		var width := float(spec["width"])
		return {"seamless": true, "tileable": "x", "path_width_cells": width, "ppc": size.y / width, "tile_cells": snappedf(width * size.x / maxf(1.0, size.y), 0.001)}
	return {"seamless": true, "tileable": "xy", "tile_cells": float(spec["cells"]), "ppc": size.x / float(spec["cells"])}
