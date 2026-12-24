class_name LibFolderSuggest
extends RefCounted
## "Suggest folders": which own folders (LibFolders) a list of library items could go into, from names, tags, file paths and
## functional category – German and English word lists per category of the library. Pure: no autoload, no scene tree, no
## change of anything; may run on a worker (LibFolders.suggest_async).
##
##   records  [{id, name, category, tags: [String], file (path inside the collection), type (creature type), collection}]
##   suggest(cat, records, existing, names, core) -> {cat, groups: [{key, name (English), icon, color, folder, ids, on}], rest: [ids]}
##            on = false: a new folder for one single item, listed last (core = true: but not for the basic materials, CORE)
##            existing = [{id, name}] folders at the top of the category: a group that fits one goes into it ("folder" = its id)
##   key_for(cat, record) -> group key ("" = nothing fits)
##
## How a word decides: the name counts more than tags, tags more than folders of the file. In a name the LAST word weighs
## most ("wooden fence" is a fence, "Steinmauer" is a wall), words after "with / mit / on / auf …" little. Inside a word
## what stands at its END wins ("Schatztruhe" is a chest, "Steinmauer" a wall), else the longest pattern. Tags and file folders that (nearly) all items
## of a collection share say nothing and are left out ("Stone dungeon pack" on every picture).
##
## Patterns: "stone" = the word (also with a plural ending), "stein*" = starts with, "*boden" = ends with, "*holz*" = holds.

const NAME_WEIGHT := 1.0
const LAST_BONUS := 0.35              # added for the last word of a name (the ones before: in proportion)
const TAG_WEIGHT := 0.6
const PATH_WEIGHT := 0.5
const TYPE_WEIGHT := 2.0              # a creature's type
const SIDE_WORDS := ["with", "without", "on", "in", "under", "and", "over", "mit", "ohne", "auf", "im", "unter", "und", "am"]
const SIDE_WEIGHT := 0.45
const SHARED_FROM := 12               # a collection with fewer items: no tag counts as shared
const SHARED_PART := 0.9
const LOOKS := ["mossy", "moosig", "moosiger", "moosige", "moosiges", "bemoost", "bemooster", "bemooste"]   # only how something looks
const LOOKS_WEIGHT := 0.8
const FLOORS := ["boden", "fläche", "decke"]    # "Eisboden", "Sandsteinboden": what stands before it counts
const ENDINGS := ["s", "es", "n", "en", "e", "er", "y"]

## category -> [[key, English name, icon, colour, words, weight (optional)], …]. Order = order of ties.
const SETS := {
	"surface": [
		["roof", "Roofs", "house", "#ef918b", ["roof*", "*roof", "roofing", "shingle*", "thatch*", "dach*", "*dach", "*dächer", "schindel*", "reet*", "*dachziegel"], 1.25],
		["snow", "Snow", "snowflake", "#7db7e8", ["snow*", "ice", "icy", "frozen*", "frost*", "glacier*", "schnee*", "*schnee", "eis", "eisfläche*", "eisig*", "gefroren*", "vereist*", "gletscher*", "verschneit*", "eisboden", "packeis*", "gletschereis"], 1.35],
		["lava", "Lava", "flame", "#ef918b", ["lava*", "magma*", "molten*", "vulkan*", "volcan*", "ember*", "glut*"], 1.3],
		["water", "Water", "droplets", "#7db7e8", ["water*", "*water", "river*", "lake*", "ocean*", "sea", "stream*", "pond*", "puddle*", "wasser*", "*wasser", "fluss*", "flüsse", "meer*", "bach", "teich*", "ozean*", "pfütze*", "wellen", "waves"]],
		["swamp", "Swamp", "cloud-fog", "#93cf9d", ["swamp*", "marsh*", "bog", "mire", "sumpf*", "sümpfe", "moor*", "sumpfwasser*"], 1.2],
		["fences", "Walls##folder", "brick-wall", "#d4ba7f", ["wall", "*wall", "fence*", "hedge*", "palisade*", "railing*", "mauer*", "*mauer", "*mauern", "wand", "wände", "*zaun", "zaun*", "zäune", "hecke*", "geländer*", "palisade*"]],
		["roads", "Roads", "route", "#d4ba7f", ["road*", "*road", "path", "pathway*", "trail*", "street*", "track*", "bridge*", "straße*", "strasse*", "*straße", "weg", "wege", "*weg", "pfad*", "brücke*", "*brücke", "steg"]],
		["cobble", "Paving", "grid-3x3", "#bba7ea", ["cobble*", "cobbled", "cobblestone*", "paving*", "paved", "pavement*", "flagstone*", "pflaster*", "*pflaster", "kopfstein*", "gehweg*", "pflasterstein", "*pflasterstein*"], 1.05],
		["brick", "Bricks", "blocks", "#ef918b", ["brick*", "*bricks", "ziegel*", "backstein*", "klinker*", "lehmziegel", "*ziegel"]],
		["tiles", "Tiles", "layout-dashboard", "#86c6ba", ["tile*", "tiled", "checker*", "mosaic*", "ceramic*", "fliese*", "*fliesen", "kachel*", "mosaik*", "schachbrett*", "platten", "*platten"]],
		["wood", "Wood", "axe", "#e2ad6b", ["wood*", "*wood", "plank*", "floorboard*", "parquet*", "timber*", "deck", "bark", "holz*", "*holz", "hölzern*", "diele*", "*dielen", "*bretter", "brett*", "parkett*", "bohlen", "rinde", "fachwerk*"]],
		["metal", "Metal", "shield", "#7fb3d5", ["metal*", "iron*", "steel*", "rust*", "copper*", "bronze*", "brass*", "grate*", "metall*", "eisen*", "stahl*", "rost*", "kupfer*", "messing*", "gitter*", "eisenplatte", "metallplatte", "stahlplatte"]],
		["fabric", "Fabric", "scissors", "#dfa5cf", ["carpet*", "rug", "fabric*", "cloth*", "leather*", "teppich*", "*teppich", "stoff*", "leder*", "leinen*"]],
		["leaves", "Leaves", "wind", "#93cf9d", ["leaf*", "leaves", "foliage*", "undergrowth*", "laub*", "*laub", "blatt", "blätter*", "waldboden*", "forest*", "unterholz*", "woodland*"]],
		["grass", "Grass", "trees", "#93cf9d", ["grass*", "*grass", "meadow*", "lawn*", "moss*", "clover*", "gras*", "gräser", "*gras", "wiese*", "*wiese", "rasen*", "moos*", "field*", "feld*", "*moos"]],
		["gravel", "Gravel", "circle-dot", "#d4ba7f", ["gravel*", "pebble*", "rubble*", "scree*", "kies*", "schotter*", "geröll*", "schutt*", "*kiesweg", "*schotterweg"]],
		["sand", "Sand", "sun", "#e9c75e", ["sand", "sandy", "desert*", "dune*", "beach*", "sandig*", "sandboden*", "sandstrand*", "strand*", "wüste*", "düne*"]],
		["earth", "Earth", "layers", "#e2ad6b", ["earth*", "dirt*", "soil*", "mud*", "clay*", "ground*", "farmland*", "erde", "erd*", "*erde", "lehm*", "schlamm*", "matsch*", "acker*", "dreck*"]],
		["cave", "Caves", "eclipse", "#bba7ea", ["cave*", "cavern*", "höhle*", "*höhle", "grotte*"], 0.95],
		["stone", "Stone", "mountain", "#7fb3d5", ["stone*", "*stone", "rock*", "granite*", "marble*", "slate*", "basalt*", "cliff*", "stein*", "*stein", "*steine", "steinig*", "fels*", "granit*", "marmor*", "schiefer*", "gemauert*", "dungeon*", "kerker*", "verlies*", "masonry*"]],
	],
	"object": [
		["door", "Doors", "door-closed", "#e2ad6b", ["door*", "*door", "gate*", "window*", "portcullis*", "tür*", "*tür", "tor", "tore", "*tor", "fenster*", "fallgitter*", "torbogen*", "archway*", "*gate", "*fenster"]],
		["wall", "Walls##folder", "brick-wall", "#d4ba7f", ["wall", "*wall", "fence*", "pillar*", "column*", "mauer*", "*mauer", "wand", "wände", "zaun*", "*zaun", "säule*", "pfeiler*"]],
		["stairs", "Stairs", "layers", "#7fb3d5", ["stair*", "ladder*", "steps", "treppe*", "*treppe", "leiter*", "stufen", "*staircase"]],
		["light", "Lights", "flame", "#e9c75e", ["torch*", "candle*", "lantern*", "lamp*", "campfire*", "fire*", "brazier*", "chandelier*", "*leuchter", "light", "fackel*", "kerze*", "laterne*", "lampe*", "feuer*", "*feuer", "kohlebecken*", "leuchter*", "licht", "kamin*", "fireplace*"]],
		["plant", "Plants", "trees", "#93cf9d", ["tree*", "*tree", "bush*", "plant*", "flower*", "shrub*", "mushroom*", "vine*", "root*", "log", "stump*", "fern*", "leaves", "baum*", "*baum", "bäume", "busch*", "büsche", "pflanze*", "blume*", "strauch*", "pilz*", "ranke*", "wurzel*", "baumstamm*", "farn*", "oak*", "pine*", "birch*", "willow*", "palm*", "spruce*", "reed*", "potted", "boxwood*", "eiche*", "*eiche", "tanne*", "*tanne", "birke*", "buche", "buchen", "weide", "fichte*", "kiefer*", "palme*", "schilf*", "blumentopf*"]],
		["rock", "Rocks", "mountain", "#7fb3d5", ["rock*", "boulder*", "stone", "crystal*", "stalagmite*", "rubble*", "fels*", "*fels", "stein", "steine", "*brocken", "kristall*", "geröll*", "stalagmit*", "steinkreis*", "standing"]],
		["container", "Containers", "package", "#e2ad6b", ["barrel*", "crate*", "chest*", "box*", "sack*", "basket*", "bucket*", "pot", "jar*", "vase*", "fass", "fässer", "*fass", "kiste*", "*kiste", "truhe*", "*truhe", "korb*", "körbe", "eimer*", "krug*", "krüge", "topf", "töpfe", "cauldron*", "kettle*", "*topf", "kessel*", "*korb", "*eimer", "*krug"]],
		["furniture", "Furniture", "house", "#d4ba7f", ["furniture*", "table*", "chair*", "bench*", "bed", "bookshelf*", "shelf*", "shelves", "cabinet*", "wardrobe*", "desk*", "throne*", "stool*", "carpet*", "rug", "möbel*", "tisch*", "*tisch", "stuhl*", "stühle", "*stuhl", "bank", "bänke", "bett*", "regal*", "*regal", "schrank*", "schränke", "*schrank", "thron*", "hocker*", "teppich*", "*bed", "bunkbed*", "*chair", "sofa*", "couch*", "bookcase*", "counter*", "*bett", "*bank", "sessel*", "*sessel", "tresen*", "theke*"]],
		["book", "Books", "book", "#bba7ea", ["book*", "scroll*", "letter*", "paper*", "buch*", "bücher*", "schriftrolle*", "brief*", "papier*", "pergament*", "*buch"]],
		["weapon", "Weapons", "swords", "#ef918b", ["weapon*", "sword*", "bow", "arrow*", "shield*", "axe*", "spear*", "dagger*", "armor*", "armour*", "waffe*", "schwert*", "bogen", "pfeil*", "schild*", "axt", "äxte", "speer*", "dolch*", "rüstung*"]],
		["treasure", "Treasures", "key", "#e9c75e", ["treasure*", "gold*", "coin*", "gem*", "jewel*", "key", "schatz*", "schätze", "münze*", "edelstein*", "juwel*", "schlüssel*"]],
		["trap", "Traps", "target", "#ef918b", ["trap*", "spike*", "pit", "falle*", "*falle", "stachel*", "fallgrube*"]],
		["vehicle", "Vehicles", "compass", "#7db7e8", ["cart*", "wagon*", "carriage*", "boat*", "ship*", "karren*", "wagen*", "*wagen", "kutsche*", "boot*", "schiff*", "*schiff", "*boat", "*ship", "*boot"]],
		["building", "Buildings", "castle", "#bba7ea", ["house*", "building*", "tower*", "ruin*", "hut", "tent*", "bridge*", "well", "statue*", "altar*", "grave*", "tomb*", "haus", "häuser", "gebäude*", "turm*", "türme", "hütte*", "zelt*", "brücke*", "brunnen*", "grab*", "gräber", "fountain*", "coffin*", "sarcophag*", "sarg*", "särge", "sarkophag*"]],
		["remains", "Remains", "skull", "#ef918b", ["blood*", "bone*", "skull*", "skeleton*", "corpse*", "web*", "cobweb*", "blut*", "knochen*", "schädel*", "skelett*", "leiche*", "spinnweb*", "spinnennetz*"]],
		["magic", "Magic", "sparkles", "#bba7ea", ["magic*", "rune*", "portal*", "potion*", "ritual*", "magie*", "magisch*", "zauber*", "trank", "tränke", "*trank", "teleport*"]],
		["food", "Food", "store", "#93cf9d", ["food*", "bread*", "fruit*", "meat*", "plate*", "mug*", "bottle*", "essen", "brot*", "obst*", "fleisch*", "teller*", "becher*", "flasche*", "*flasche", "cake*", "torte*", "kuchen*"]],
		["tool", "Tools", "hammer", "#7fb3d5", ["tool*", "anvil*", "hammer*", "shovel*", "rope*", "werkzeug*", "amboss*", "schaufel*", "seil*", "gear", "gears", "zahnrad*", "zahnräder"]],
	],
	"being": [
		["dragon", "Dragons", "flame", "#ef918b", ["dragon*", "*dragon", "wyvern*", "drake*", "kobold*", "drache*", "*drache", "drachen*", "lindwurm*"]],
		["undead", "Undead creatures", "skull", "#bba7ea", ["undead*", "skeleton*", "zombie*", "ghoul*", "ghost*", "vampire*", "lich*", "wraith*", "mumm*", "specter*", "untot*", "skelett*", "geist*", "gespenst*", "vampir*", "ghul*", "banshee*", "wight*"]],
		["goblinoid", "Goblins and orcs", "axe", "#93cf9d", ["goblin*", "hobgoblin*", "bugbear*", "goblinoid*", "orc", "ork*", "*ork", "gnoll*", "grottenschrat*"]],
		["giant", "Giants", "mountain", "#d4ba7f", ["giant", "ogre*", "troll*", "ettin*", "cyclops*", "riese*", "*riese", "oger*", "zyklop*"], 0.95],
		["fiend", "Fiends", "zap", "#ef918b", ["fiend*", "demon*", "devil*", "imp", "dämon*", "teufel*", "unhold*", "*teufel", "*dämon"]],
		["elemental", "Elementals", "wind", "#7db7e8", ["elemental*", "mephit*", "genie*", "elementar*", "dschinn*", "*elementar"]],
		["fey", "Fey", "sparkles", "#dfa5cf", ["fey*", "fairy*", "dryad*", "satyr*", "pixie*", "sprite*", "hag", "feenwesen*", "fee", "feen", "dryade*", "hexe*"]],
		["celestial", "Celestials", "sun", "#e9c75e", ["celestial*", "angel*", "unicorn*", "himmlisch*", "engel*", "einhorn*"]],
		["construct", "Constructs", "wrench", "#7fb3d5", ["construct*", "golem*", "animated", "konstrukt*", "*golem"]],
		["aberration", "Aberrations", "eye", "#bba7ea", ["aberration*", "beholder*", "mimic*", "aberration*", "betrachter*", "mimik*", "flayer*", "illithid*", "gedankenschinder*"]],
		["ooze", "Oozes", "droplets", "#93cf9d", ["ooze*", "slime*", "jelly*", "pudding*", "schlick*", "schleim*", "gallert*", "gelatinous*"]],
		["plantbeing", "Plant creatures", "trees", "#93cf9d", ["plant*", "treant*", "shambling*", "fungus*", "pflanze*", "baumhirte*"]],
		["beast", "Animals", "footprints", "#d4ba7f", ["beast*", "animal*", "wolf*", "wolves", "bear", "horse*", "dog", "cat", "rat", "spider*", "snake*", "boar*", "eagle*", "raven*", "lion*", "tier", "tiere*", "wölfe", "bär*", "pferd*", "hund*", "katze*", "ratte*", "spinne*", "schlange*", "wildschwein*", "adler*", "rabe*", "löwe*", "bat", "crow*", "beetle*", "scorpion*", "*wolf", "*bär", "*pferd", "*hund", "*ratte", "*spinne", "*schlange", "*adler", "*käfer", "krähe*", "fledermaus*", "fledermäuse", "skorpion*"]],
		["hero", "Heroes", "star", "#e9c75e", ["hero*", "player*", "pc", "adventurer*", "wizard*", "fighter*", "rogue*", "cleric*", "paladin*", "ranger*", "bard*", "druid*", "barbarian*", "warlock*", "sorcerer*", "monk*", "held*", "heldin*", "spieler*", "abenteurer*", "magier*", "kämpfer*", "schurke*", "kleriker*", "waldläufer*", "barde*", "druide*", "barbar*", "hexenmeister*", "mönch*", "mage", "mages"], 0.85],
		["folk", "People", "users", "#e2ad6b", ["npc*", "villager*", "townsfolk*", "commoner*", "guard*", "noble*", "bandit*", "merchant*", "soldier*", "human*", "humanoid*", "elf*", "elv*", "dwar*", "halfling*", "cultist*", "nsc*", "dorfbewohner*", "bürger*", "wache*", "wächter*", "adlig*", "räuber*", "händler*", "soldat*", "mensch*", "zwerg*", "halbling*", "kultist*", "innkeeper*", "barkeep*", "*smith", "knight*", "king", "queen*", "prince*", "beggar*", "captain*", "priest*", "peasant*", "farmer*", "dragonborn*", "tiefling*", "gnome*", "*wache", "*wächter", "wirt", "wirtin*", "*schmied", "ritter*", "*ritter", "könig*", "*könig", "prinz*", "bettler*", "hauptmann*", "kapitän*", "priester*", "bauer*", "bäuerin*", "*elf", "*elfe", "drachenblüt*", "gnom*"], 0.95],
		["monster", "Monsters", "ghost", "#ef918b", ["monster*", "monstrosit*", "monstrosität*", "owlbear*", "werewolf", "werewolv*", "minotaur*", "hydra*", "basilisk*", "manticore*", "griffon*", "griffin*", "eulenbär*", "werwolf*", "werwölf*", "mantikor*", "greif*"]],
	],
	"sound": [
		["musicf", "Music", "music", "#dfa5cf", ["music*", "song*", "theme*", "melody*", "lute*", "musik*", "lied", "lieder", "melodie*", "laute", "*musik", "*lied"]],
		["steps", "Footsteps", "footprints", "#d4ba7f", ["footstep*", "step", "steps", "walking*", "running*", "schritt*", "*schritte", "laufen*"], 1.4],
		["weather", "Weather", "cloud-rain", "#7db7e8", ["rain*", "*rain", "thunder*", "storm*", "wind*", "hail*", "blizzard*", "lightning*", "weather*", "regen*", "*regen", "donner*", "gewitter*", "sturm*", "hagel*", "blitz*", "wetter*", "schneesturm*", "*wind", "*sturm", "*gewitter", "*donner"], 1.1],
		["water", "Water", "droplets", "#7db7e8", ["water*", "river*", "stream*", "ocean*", "waves", "sea", "lake*", "creek*", "drip*", "wasser*", "bach", "bäche", "fluss*", "meer*", "wellen", "brandung*", "tropf*"]],
		["fire", "Fire", "flame", "#ef918b", ["fire*", "campfire*", "torch*", "crackl*", "feuer*", "*feuer", "fackel*", "knistern*"]],
		["nature", "Nature", "trees", "#93cf9d", ["nature*", "forest*", "bird*", "cricket*", "frog*", "jungle*", "leaves", "natur*", "wald*", "vogel*", "vögel*", "grille*", "frosch*", "frösche", "dschungel*", "laub*", "outside*", "outdoor*", "draußen", "draussen"]],
		["combat", "Combat", "swords", "#ef918b", ["sword*", "battle*", "combat*", "fight*", "hit", "arrow*", "bow", "weapon*", "explosion*", "schwert*", "kampf*", "schlacht*", "treffer*", "pfeil*", "waffe*"]],
		["creature", "Animals and monsters", "skull", "#bba7ea", ["monster*", "growl*", "roar*", "dragon*", "wolf*", "zombie*", "goblin*", "knurren*", "brüllen*", "drache*", "wölfe", "horse*", "pferd*", "ghost*", "geist*", "hoof*", "hooves", "hufe*", "huf"]],
		["door", "Doors", "door-closed", "#e2ad6b", ["door*", "gate*", "lock*", "lever*", "chain*", "creak*", "tür*", "tor", "schloss*", "hebel*", "kette*", "knarren*", "*knarren"]],
		["magic", "Magic", "sparkles", "#bba7ea", ["magic*", "spell*", "portal*", "ritual*", "magie*", "zauber*"]],
		["town", "Towns", "store", "#d4ba7f", ["tavern*", "inn", "market*", "town*", "city*", "crowd*", "village*", "taverne*", "gasthaus*", "markt*", "stadt*", "dorf*", "menge*", "voices", "stimmen*"]],
		["dungeon", "Dungeons", "castle", "#7fb3d5", ["dungeon*", "cave*", "crypt*", "verlies*", "höhle*", "gruft*", "kerker*"]],
	],
	"map": [
		["world", "World maps", "globe", "#7db7e8", ["world*", "region*", "continent*", "kingdom*", "weltkarte*", "welt", "kontinent*", "königreich*"], 1.1],
		["tavern", "Houses", "house", "#e2ad6b", ["tavern*", "inn", "house*", "mansion*", "shop*", "cottage*", "taverne*", "gasthaus*", "haus", "häuser", "villa*", "laden", "hütte*"]],
		["castle", "Castles", "castle", "#bba7ea", ["castle*", "fort*", "keep", "tower*", "citadel*", "burg*", "schloss*", "festung*", "turm*", "throne*", "thronsaal*"]],
		["temple", "Temples", "crown", "#e9c75e", ["temple*", "church*", "shrine*", "crypt*", "tomb*", "graveyard*", "cemetery*", "tempel*", "kirche*", "schrein*", "gruft*", "krypta*", "friedhof*", "grab*"]],
		["town", "Towns", "store", "#d4ba7f", ["town*", "city*", "village*", "market*", "street*", "harbor*", "harbour*", "stadt*", "dorf*", "markt*", "gasse*", "hafen*"]],
		["cave", "Caves", "eclipse", "#7fb3d5", ["cave*", "cavern*", "mine", "mines", "underdark*", "höhle*", "*höhle", "grotte*", "bergwerk*"]],
		["dungeon", "Dungeons", "key", "#7fb3d5", ["dungeon*", "prison*", "sewer*", "vault*", "lair*", "verlies*", "kerker*", "gefängnis*", "kanalisation*", "gewölbe*"]],
		["ship", "Coast", "compass", "#7db7e8", ["ship*", "boat*", "coast*", "beach*", "island*", "sea", "ocean*", "schiff*", "*schiff", "boot*", "küste*", "*küste", "strand*", "insel*", "meer*"]],
		["snow", "Snow", "snowflake", "#7db7e8", ["snow*", "ice", "frozen*", "arctic*", "winter*", "schnee*", "eis", "eishöhle*", "gefroren*"], 1.3],
		["swamp", "Swamp", "cloud-fog", "#93cf9d", ["swamp*", "marsh*", "bog", "sumpf*", "moor*"]],
		["desert", "Desert", "sun", "#e9c75e", ["desert*", "oasis*", "dune*", "wüste*", "oase*", "düne*"]],
		["mountain", "Mountains", "mountain", "#d4ba7f", ["mountain*", "cliff*", "canyon*", "peak*", "berg*", "*berg", "gebirge*", "klippe*", "schlucht*"]],
		["forest", "Forest", "trees", "#93cf9d", ["forest*", "wood", "woods", "jungle*", "grove*", "clearing*", "wald*", "*wald", "wälder", "dschungel*", "hain", "lichtung*"]],
		["road", "Roads", "tent", "#e2ad6b", ["road*", "camp*", "bridge*", "river*", "crossroad*", "straße*", "strasse*", "weg", "lager*", "brücke*", "fluss*", "kreuzung*"]],
	],
	"effect": [
		["fire", "Fire", "flame", "#ef918b", ["fire*", "flame*", "explosion*", "burn*", "feuer*", "flamme*", "brenn*"]],
		["cold", "Ice", "snowflake", "#7db7e8", ["ice", "frost*", "cold*", "snow*", "eis", "kälte*", "schnee*"]],
		["lightning", "Lightning", "zap", "#e9c75e", ["lightning*", "thunder*", "electric*", "spark*", "blitz*", "donner*", "funke*", "elektr*"]],
		["poison", "Poison", "skull", "#93cf9d", ["poison*", "acid*", "toxic*", "gift*", "säure*"]],
		["smoke", "Smoke", "cloud-fog", "#7fb3d5", ["smoke*", "fog*", "mist*", "cloud*", "dust*", "rauch*", "nebel*", "wolke*", "staub*"]],
		["blood", "Blood", "heart", "#ef918b", ["blood*", "blut*"]],
		["water", "Water", "droplets", "#7db7e8", ["water*", "splash*", "wasser*", "spritz*"]],
		["heal", "Healing", "sun", "#e9c75e", ["heal*", "holy*", "light", "radiant*", "heil*", "licht*", "strahlen*"]],
		["magic", "Magic", "sparkles", "#bba7ea", ["magic*", "spell*", "rune*", "portal*", "arcane*", "aura*", "magie*", "magisch*", "zauber*", "arkan*"]],
	],
	"light": [
		["fire", "Fire", "flame", "#ef918b", ["torch*", "candle*", "campfire*", "fire*", "lantern*", "brazier*", "fackel*", "kerze*", "feuer*", "*feuer", "laterne*", "kohlebecken*"]],
		["lamp", "Lamps", "lamp", "#e9c75e", ["lamp*", "chandelier*", "street*", "lampe*", "leuchter*"]],
		["magic", "Magic", "sparkles", "#bba7ea", ["magic*", "spell*", "crystal*", "rune*", "magie*", "magisch*", "zauber*", "kristall*"]],
		["sky", "Sun and moon", "moon", "#7db7e8", ["moon*", "sun*", "day*", "star*", "mond*", "sonne*", "tageslicht*", "sterne*"]],
	],
	"handout": [
		["letter", "Letters", "scroll", "#d4ba7f", ["letter*", "note", "scroll*", "contract*", "diary*", "poster*", "brief*", "notiz*", "schriftrolle*", "vertrag*", "tagebuch*", "steckbrief*", "plakat*"]],
		["map", "Maps", "map", "#93cf9d", ["map", "*map", "karte*", "*karte", "plan", "pläne"]],
		["person", "People", "users", "#e2ad6b", ["portrait*", "npc*", "porträt*", "nsc*", "person*"]],
		["item", "Items", "key", "#bba7ea", ["item*", "artifact*", "ring", "key", "gegenstand*", "gegenstände", "artefakt*", "schlüssel*"]],
	],
}
## Words that only look like one of a group (set -> patterns): they say nothing.
const NOT := {
	"object": ["schildkröte*", "regenbogen*", "keyboard*", "signet*", "showe*"],
	"sound": ["windmill*", "windmühle*", "windspiel*", "windchime*"],
}
## Groups offered for the whole category even when only one entry fits: what every user expects to find.
const CORE := {"surface": ["stone", "earth", "grass", "snow", "sand", "wood", "water"]}
## Categories of the library (LibFolders.CATS) -> set.
const SET_OF := {
	"surface": "surface", "image": "object", "composite": "object", "token": "being", "creature": "being", "sound": "sound",
	"map": "map", "map_image": "map", "effect": "effect", "light": "light", "handout": "handout",
}
## The functional category decides alone: category of the library -> {item category: group key}.
const FORCED := {
	"surface": {"roof": "roof"},
	"image": {"portal": "door", "wall": "wall", "light_texture": "light_tex", "portrait": "portrait"},
	"sound": {"music": "musicf"},
}
## Groups only FORCED leads to.
const EXTRA := {
	"image": [["portrait", "Portraits", "user", "#e2ad6b", []], ["light_tex", "Light textures", "lightbulb", "#e9c75e", []]],
}

## Set name -> {exact: {word: [group, length]}, ends: [[part, mode, group]]}, prepared once.
static var _rules: Dictionary = {}
static var _lock := Mutex.new()


## The groups of a category: [[key, English name, icon, colour, words, weight?], …].
static func groups_of(cat: String) -> Array:
	var out: Array = (SETS.get(SET_OF.get(cat, ""), []) as Array).duplicate()
	out.append_array(EXTRA.get(cat, []))
	return out


## names: {English group name: name in the app's language} – a folder called like that is recognised too.
static func suggest(cat: String, records: Array, existing: Array = [], names: Dictionary = {}, core: bool = false) -> Dictionary:
	var sets := groups_of(cat)
	var by := {}
	var rest: Array = []
	var shared := _shared(records)
	var memo := {}
	for r: Dictionary in records:
		var key := _key_for(cat, r, shared.get(str(r.get("collection", "")), {}), memo)
		if key.is_empty():
			rest.append(str(r["id"]))
		else:
			(by.get_or_add(key, []) as Array).append(str(r["id"]))
	var groups: Array = []
	var single: Array = []
	for g: Array in sets:
		if not by.has(g[0]):
			continue
		var ids: Array = by[g[0]]
		var into := _existing_for(cat, g, existing, names)
		var on := ids.size() > 1 or not into.is_empty() or (core and (CORE.get(cat, []) as Array).has(g[0]))
		(groups if on else single).append({"key": g[0], "name": g[1], "icon": g[2], "color": g[3], "folder": into, "ids": ids, "on": on})
	return {"cat": cat, "groups": groups + single, "rest": rest}


static func key_for(cat: String, record: Dictionary) -> String:
	return _key_for(cat, record, {}, {})


## An existing folder that means the same: it has the name of the group, or its name is one word of the group's list
## ("Stein", "Steine", "Stone" for Stone).
static func _existing_for(cat: String, group: Array, existing: Array, names: Dictionary) -> String:
	for f: Dictionary in existing:
		var name := str(f.get("name", "")).to_lower()
		if name == str(group[1]).get_slice("##", 0).to_lower() or name == str(names.get(group[1], group[1])).to_lower():
			return str(f["id"])
	for f: Dictionary in existing:
		var words := words_of(str(f.get("name", "")))
		if words.size() == 1:
			var hit := _word_hit(str(SET_OF.get(cat, "")), words[0])
			if not hit.is_empty() and hit[0] == group[0] and int(hit[1]) >= words[0].length() - 2:
				return str(f["id"])
	return ""


static func _key_for(cat: String, r: Dictionary, shared: Dictionary, memo: Dictionary) -> String:
	var forced := str((FORCED.get(cat, {}) as Dictionary).get(str(r.get("category", "")), ""))
	if not forced.is_empty():
		return forced
	var set_name := str(SET_OF.get(cat, ""))
	if set_name.is_empty():
		return ""
	var best := {}                     # group key -> [name, tag, path, type] – the strongest hit of each source
	var words := words_of(str(r.get("name", "")))
	var side := 1.0
	for i in words.size():
		if i > 0 and SIDE_WORDS.has(words[i]):
			side = SIDE_WEIGHT
			continue
		_note(best, set_name, words[i], 0, (NAME_WEIGHT + LAST_BONUS * float(i + 1) / words.size()) * side * (LOOKS_WEIGHT if LOOKS.has(words[i]) else 1.0), memo)
	var tags: Variant = r.get("tags", [])
	if tags is Array:
		for t: Variant in tags:
			if not shared.has("t:" + str(t).to_lower()):
				for w in words_of(str(t)):
					_note(best, set_name, w, 1, TAG_WEIGHT, memo)
	var parts := str(r.get("file", "")).get_base_dir().split("/", false)
	for p in parts:
		if not shared.has("p:" + p.to_lower()):
			for w in words_of(p):
				_note(best, set_name, w, 2, PATH_WEIGHT, memo)
	for w in words_of(str(r.get("type", ""))):
		_note(best, set_name, w, 3, TYPE_WEIGHT, memo)
	var out := ""
	var top := 0.0
	for g: Array in SETS[set_name]:                 # in the order of the set: the first of equals wins
		if best.has(g[0]):
			var b: Array = best[g[0]]
			var sum := (float(b[0]) + float(b[1]) + float(b[2]) + float(b[3])) * (float(g[5]) if g.size() > 5 else 1.0)
			if sum > top + 0.0001:
				top = sum
				out = str(g[0])
	return out


static func _note(best: Dictionary, set_name: String, word: String, source: int, weight: float, memo: Dictionary) -> void:
	if not memo.has(word):
		memo[word] = _word_hit(set_name, word)
	var hit: Array = memo[word]
	if hit.is_empty():
		return
	var b: Array = best.get_or_add(hit[0], [0.0, 0.0, 0.0, 0.0])
	b[source] = maxf(b[source], weight)


## Tags and file folders nearly all items of a collection have: {collection: {"t:tag" / "p:folder": true}}.
static func _shared(records: Array) -> Dictionary:
	var n := {}
	var seen := {}
	for r: Dictionary in records:
		var col := str(r.get("collection", ""))
		n[col] = int(n.get(col, 0)) + 1
		var c: Dictionary = seen.get_or_add(col, {})
		var own := {}
		if r.get("tags") is Array:
			for t: Variant in r["tags"]:
				own["t:" + str(t).to_lower()] = true
		for p in str(r.get("file", "")).get_base_dir().split("/", false):
			own["p:" + p.to_lower()] = true
		for k: String in own:
			c[k] = int(c.get(k, 0)) + 1
	var out := {}
	for col: String in seen:
		if int(n[col]) < SHARED_FROM:
			continue
		var c: Dictionary = seen[col]
		var s := {}
		for k: String in c:
			if int(c[k]) >= int(n[col]) * SHARED_PART:
				s[k] = true
		out[col] = s
	return out


static var _split: RegEx
static var _camel: RegEx

## Lower-case words of a name ("StoneFloor_01-b" -> stone, floor).
static func words_of(text: String) -> PackedStringArray:
	if text.is_empty():
		return PackedStringArray()
	_lock.lock()
	if _split == null:
		_camel = RegEx.create_from_string("(\\p{Ll})(\\p{Lu})")
		_split = RegEx.create_from_string("[^\\p{L}]+")
	_lock.unlock()
	var out := PackedStringArray()
	for w in _split.sub(_camel.sub(text, "$1 $2", true), " ", true).to_lower().split(" ", false):
		if w.length() > 1:
			out.append(w)
	return out


## [group key, matched length] of one lower-case word, [] = none.
static func _word_hit(set_name: String, word: String) -> Array:
	var hit := _hit(set_name, word)
	if hit.is_empty():
		for f: String in FLOORS:
			if word.length() > f.length() + 2 and word.ends_with(f):
				return _hit(set_name, word.left(-f.length()))
	return hit if hit.is_empty() or not str(hit[0]).is_empty() else []


## As _word_hit(), ["", length] = a word of NOT.
static func _hit(set_name: String, word: String) -> Array:
	var rules := _rules_for(set_name)
	var exact: Dictionary = rules["exact"]
	if exact.has(word):
		return [exact[word], word.length()]
	for e: String in ENDINGS:
		if word.length() > e.length() + 2 and word.ends_with(e) and exact.has(word.left(-e.length())):
			return [exact[word.left(-e.length())], word.length() - e.length()]
	var key := ""
	var length := 0
	var last := false                  # the pattern found stands at the end of the word
	for p: Array in rules["parts"]:
		var part: String = p[0]
		var n := part.length()
		if n > word.length() or (last and n <= length):
			continue
		var pos := -1
		match int(p[1]):
			0: pos = 0 if word.begins_with(part) else -1
			1: pos = word.length() - n if word.ends_with(part) else -1
			_: pos = word.rfind(part)
		var ends := pos + n == word.length()
		if pos < 0 or (last and not ends) or (last == ends and n <= length):
			continue
		key = p[2]
		length = n
		last = ends
	return [key, length] if length > 0 else []


static func _rules_for(set_name: String) -> Dictionary:
	_lock.lock()
	if not _rules.has(set_name):
		var exact := {}
		var parts: Array = []
		for g: Array in [["", "", "", "", NOT.get(set_name, [])]] + (SETS.get(set_name, []) as Array):
			for w: String in g[4]:
				var from := w.begins_with("*")
				var to := w.ends_with("*")
				var bare := w.trim_prefix("*").trim_suffix("*")
				if not exact.has(bare):
					exact[bare] = g[0]
				if from or to:
					parts.append([bare, 2 if from and to else (1 if from else 0), g[0]])
		_rules[set_name] = {"exact": exact, "parts": parts}
	var out: Dictionary = _rules[set_name]
	_lock.unlock()
	return out
