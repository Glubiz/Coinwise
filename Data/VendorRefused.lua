local _, ns = ...

-- Items the game gives a sell price although no vendor buys them. A real sale overrides an entry.
ns.VendorRefused = {
  [5530] = true, -- Blinding Powder
  [11084] = true, -- Large Glimmering Shard
}
