local _, ns = ...

-- Starter list of places and what they are known for. No drop rates: the addon measures your own.
ns.FarmData = {
  -- Mobs
  { key = "mob:westfall:jangolode", kind = "mob", name = "Gnolls at Jangolode Mine", zone = "Westfall", x = 46, y = 19, min = 11, max = 14, elite = false, drops = { 2589 } },
  { key = "mob:barrens:kolkar", kind = "mob", name = "Kolkar centaurs at Lushwater Oasis", zone = "The Barrens", x = 46, y = 39, min = 12, max = 16, elite = false, drops = { 2589 } },
  { key = "mob:hillsbrad:durnholde", kind = "mob", name = "Syndicate at Durnholde Keep", zone = "Hillsbrad Foothills", x = 79, y = 43, min = 20, max = 22, elite = false, drops = { 2592, 2589 } },
  { key = "mob:wetlands:mosshide", kind = "mob", name = "Mosshide gnolls", zone = "Wetlands", x = 36, y = 31, min = 20, max = 27, elite = false, drops = { 2592, 2589 } },
  { key = "mob:arathi:witherbark", kind = "mob", name = "Trolls at Witherbark Village", zone = "Arathi Highlands", x = 67, y = 69, min = 30, max = 36, elite = false, drops = { 4306 } },
  { key = "mob:stranglethorn:bloodscalp", kind = "mob", name = "Bloodscalp trolls", zone = "Stranglethorn Vale", x = 24, y = 12, min = 33, max = 37, elite = false, drops = { 4306 } },
  { key = "mob:stranglethorn:water", kind = "mob", name = "Water elementals off the Savage Coast", zone = "Stranglethorn Vale", min = 36, max = 37, elite = false, drops = { 7070 } },
  { key = "mob:arathi:inner-binding", kind = "mob", name = "Rumbling Exiles at the Circle of Inner Binding", zone = "Arathi Highlands", x = 36, y = 58, min = 38, max = 39, elite = false, drops = { 7067 } },
  { key = "mob:arathi:east-binding", kind = "mob", name = "Cresting Exiles at the Circle of East Binding", zone = "Arathi Highlands", min = 38, max = 39, elite = false, drops = { 7070 } },
  { key = "mob:badlands:rock-elementals", kind = "mob", name = "Rock elementals in the south", zone = "Badlands", x = 43, y = 81, min = 39, max = 40, elite = false, drops = { 7067 } },
  { key = "mob:tanaris:southsea", kind = "mob", name = "Southsea pirates at Lost Rigger Cove", zone = "Tanaris", x = 74, y = 46, min = 44, max = 45, elite = false, drops = { 4338, 4306 } },
  { key = "mob:tanaris:dunemaul", kind = "mob", name = "Dunemaul ogres", zone = "Tanaris", x = 40, y = 54, min = 45, max = 48, elite = false, drops = { 4338 } },
  { key = "mob:felwood:jadefire-run", kind = "mob", name = "Satyrs at Jadefire Run", zone = "Felwood", x = 42, y = 18, min = 52, max = 54, elite = false, drops = { 14256, 14047 } },
  { key = "mob:western-plaguelands:andorhal", kind = "mob", name = "Undead in Andorhal", zone = "Western Plaguelands", x = 46, y = 69, min = 50, max = 56, elite = false, drops = { 14047 } },
  { key = "mob:deadwind:ogres", kind = "mob", name = "Deadwind ogres", zone = "Deadwind Pass", x = 58, y = 67, min = 55, max = 58, elite = false, drops = { 14047 } },
  { key = "mob:eastern-plaguelands:zulmashar", kind = "mob", name = "Mossflayer trolls at Zul'Mashar", zone = "Eastern Plaguelands", x = 61, y = 13, min = 57, max = 59, elite = false, drops = { 14047, 12804 } },
  { key = "mob:silithus:twilight-base", kind = "mob", name = "Cultists at the Twilight Base Camp", zone = "Silithus", x = 39, y = 45, min = 58, max = 61, elite = false, drops = { 14047 } },
  -- Herbs. Levels are the zone's.
  { key = "herb:durotar:silverleaf", kind = "herb", name = "Peacebloom and Silverleaf", zone = "Durotar", min = 1, max = 10, skill = 1, elite = false, drops = { 2447, 765 } },
  { key = "herb:barrens:briarthorn", kind = "herb", name = "Briarthorn", zone = "The Barrens", min = 10, max = 25, skill = 70, elite = false, drops = { 2450 } },
  { key = "herb:stranglethorn:kingsblood", kind = "herb", name = "Kingsblood", zone = "Stranglethorn Vale", x = 30, y = 44, min = 30, max = 45, skill = 125, elite = false, drops = { 3356 } },
  { key = "herb:stranglethorn:goldthorn", kind = "herb", name = "Goldthorn", zone = "Stranglethorn Vale", min = 30, max = 45, skill = 170, elite = false, drops = { 3821 } },
  { key = "herb:azshara:sungrass", kind = "herb", name = "Sungrass", zone = "Azshara", min = 45, max = 55, skill = 230, elite = false, drops = { 8838 } },
  { key = "herb:eastern-plaguelands:plaguebloom", kind = "herb", name = "Plaguebloom", zone = "Eastern Plaguelands", min = 53, max = 60, skill = 285, elite = false, drops = { 13466 } },
  { key = "herb:winterspring:icecap", kind = "herb", name = "Icecap", zone = "Winterspring", min = 53, max = 60, skill = 290, elite = false, drops = { 13467 } },
  -- Mining. Levels are the zone's.
  { key = "mine:durotar:copper", kind = "mine", name = "Copper veins", zone = "Durotar", min = 1, max = 10, skill = 1, elite = false, drops = { 2770 } },
  { key = "mine:hillsbrad:tin", kind = "mine", name = "Tin veins", zone = "Hillsbrad Foothills", min = 20, max = 30, skill = 65, elite = false, drops = { 2771 } },
  { key = "mine:arathi:iron", kind = "mine", name = "Iron deposits", zone = "Arathi Highlands", min = 30, max = 40, skill = 125, elite = false, drops = { 2772 } },
  { key = "mine:tanaris:mithril", kind = "mine", name = "Mithril deposits", zone = "Tanaris", min = 40, max = 50, skill = 175, elite = false, drops = { 3858 } },
  { key = "mine:winterspring:rich-thorium", kind = "mine", name = "Rich thorium veins", zone = "Winterspring", min = 53, max = 60, skill = 275, elite = false, drops = { 10620 } },
}
