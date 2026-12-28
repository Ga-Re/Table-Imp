"""The other version of each design: light for the designs made for dark grounds, dark for Parchment.

Tuned by hand. What is left out here is worked out by the app from the hues of the design (AppLooks.turned()).
"High contrast" has no folder; its light version is in ui/app_looks.gd.
"""

VERSIONS = {
    # cool slate
    "standard": {"light": {
        "colors": {"bg": "#d9e0e6", "surface": "#e9eef2", "surface2": "#e2e8ed", "surface3": "#f6f8fa", "border": "#94a3af", "accent": "#35495a", "accent_dim": "#5f788b"},
        "inks": {"line": "#6d7f8d", "line_hi": "#2b3b48", "dark": "#f8fafb", "fill": "#e6ecf0", "fill_hi": "#f7f9fb", "title": "#24323d"}}},
    # limestone and bronze
    "dwarf": {"light": {
        "colors": {"bg": "#e0dacf", "surface": "#ede8df", "surface2": "#e6e0d5", "surface3": "#f8f5ef", "border": "#b19f84", "text": "#271f14", "muted": "#594d3c", "faint": "#7d705c",
                   "accent": "#87500f", "accent_dim": "#b07c3e"},
        "inks": {"line": "#97652b", "line_hi": "#53330e", "dark": "#f7f3ea", "fill": "#eae4d9", "fill_hi": "#f8f4ec", "title": "#4c2f0d"}}},
    # birch and leaves
    "elf": {"light": {
        "colors": {"bg": "#d8e4da", "surface": "#e7efe6", "surface2": "#dfe9df", "surface3": "#f5f9f2", "border": "#95ab98", "text": "#15241d", "muted": "#43574b", "faint": "#687b6e",
                   "accent": "#1f6550", "accent_dim": "#5c9a83"},
        "inks": {"line": "#6f8264", "line_hi": "#2d4530", "dark": "#f6faf2", "fill": "#e4ede2", "fill_hi": "#f6faf3", "title": "#244233"}}},
    # lilac, silver lines
    "arcane": {"light": {
        "colors": {"bg": "#e0daef", "surface": "#ece8f6", "surface2": "#e6e1f2", "surface3": "#f8f6fc", "border": "#a99cc9", "text": "#1f1636", "muted": "#52466f", "faint": "#776c93",
                   "accent": "#5b34b0", "accent_dim": "#8b6fd0"},
        "inks": {"line": "#7d68b8", "line_hi": "#3b2478", "dark": "#f8f5fd", "fill": "#e9e4f5", "fill_hi": "#f8f6fd", "title": "#3f2585"}}},
    # pale verdigris, copper
    "gnome": {"light": {
        "colors": {"bg": "#d5e1e0", "surface": "#e5edec", "surface2": "#dde7e6", "surface3": "#f4f8f7", "border": "#93aaa9", "text": "#15262a", "muted": "#42585c", "faint": "#667b7e",
                   "accent": "#8f4a10", "accent_dim": "#bd7a3e"},
        "inks": {"line": "#a5632f", "line_hi": "#5c300f", "dark": "#f5f8f6", "fill": "#e2ebe9", "fill_hi": "#f5f9f8", "title": "#5a3010"}}},
    # old leather
    "parchment": {"dark": {
        "colors": {"bg": "#231a12", "surface": "#2c2118", "surface2": "#281e15", "surface3": "#3d3023", "border": "#6b563a", "text": "#f0e4ca", "muted": "#c0ae8d", "faint": "#907f62",
                   "accent": "#dc7a62", "accent_dim": "#8f4838", "on_accent": "#200b05"},
        "inks": {"line": "#a88659", "line_hi": "#e2c794", "dark": "#0f0a06", "fill": "#2a2017", "fill_hi": "#372b1f", "title": "#eab79f"}}},
    # white hull, cyan
    "scifi": {"light": {
        "colors": {"bg": "#d9e3ea", "surface": "#e8eff4", "surface2": "#e0e9ef", "surface3": "#f6fafc", "border": "#8fa7b5", "accent": "#0a6680", "accent_dim": "#3f9bb4"},
        "inks": {"line": "#3b8ba3", "line_hi": "#0d4659", "dark": "#f5fafc", "fill": "#e4edf3", "fill_hi": "#f6fafd", "title": "#0f4b5f"}}},
    # moss and oak
    "grove": {"light": {
        "colors": {"bg": "#dbe2cf", "surface": "#e9eee0", "surface2": "#e2e8d7", "surface3": "#f6f8f0", "border": "#a3ae8e", "text": "#1c2415", "muted": "#4b573f", "faint": "#6f7a62",
                   "accent": "#41661a", "accent_dim": "#7a9c50"},
        "inks": {"line": "#87683f", "line_hi": "#4a3517", "dark": "#f7f9f0", "fill": "#e6ecdc", "fill_hi": "#f7f9f1", "title": "#33501a"}}},
    # ash and embers
    "infernal": {"light": {
        "colors": {"bg": "#e5d9cf", "surface": "#f0e7df", "surface2": "#eae0d7", "surface3": "#faf5f0", "border": "#bb9c88", "text": "#2b1610", "muted": "#634639", "faint": "#876a5c",
                   "accent": "#a12f08", "accent_dim": "#c96a42"},
        "inks": {"line": "#a14c2c", "line_hi": "#631f08", "dark": "#faf4ee", "fill": "#eee3da", "fill_hi": "#fbf6f1", "title": "#7a2207"}}},
    # sailcloth, sea and brass
    "nautical": {"light": {
        "colors": {"bg": "#d6e2ea", "surface": "#e8eff3", "surface2": "#dfe9ef", "surface3": "#f8fafa", "border": "#93a9b8", "text": "#10222e", "muted": "#3f5665", "faint": "#637a89",
                   "accent": "#80520a", "accent_dim": "#b48538"},
        "inks": {"line": "#a07329", "line_hi": "#56390b", "dark": "#f8f9f6", "fill": "#e5edf2", "fill_hi": "#f8fafb", "title": "#1d4059"}}},
    # morning sky and gold
    "celestial": {"light": {
        "colors": {"bg": "#d9def0", "surface": "#e8ebf7", "surface2": "#e1e5f4", "surface3": "#f8f9fd", "border": "#9ca5ca", "text": "#161b38", "muted": "#474e72", "faint": "#6c7396",
                   "accent": "#7a5706", "accent_dim": "#b08d35"},
        "inks": {"line": "#a07e2c", "line_hi": "#594008", "dark": "#f9faff", "fill": "#e5e9f6", "fill_hi": "#f8f9fe", "title": "#2f376f"}}},
    # bone and moss
    "crypt": {"light": {
        "colors": {"bg": "#dbd9d0", "surface": "#e9e7e0", "surface2": "#e2e0d8", "surface3": "#f6f5f0", "border": "#a5a293", "text": "#1f1f1a", "muted": "#504f45", "faint": "#737265",
                   "accent": "#3b6326", "accent_dim": "#73995a"},
        "inks": {"line": "#75726a", "line_hi": "#37352c", "dark": "#f7f6f0", "fill": "#e6e4dc", "fill_hi": "#f6f5f0", "title": "#35342b"}}},
    # white and quiet
    "minimal": {"light": {
        "colors": {"bg": "#eceef1", "surface": "#f6f7f9", "surface2": "#f1f3f5", "surface3": "#ffffff", "border": "#c3c7cf", "text": "#191b20", "muted": "#555a65", "faint": "#777d89",
                   "accent": "#2456c4", "accent_dim": "#7f9fe6"},
        "inks": {"line": "#b4b9c3", "line_hi": "#5b6170", "dark": "#ffffff", "fill": "#f6f7f9", "fill_hi": "#ffffff", "title": "#14161a"}}},
    # neon by daylight
    "cyberpunk": {"light": {
        "colors": {"bg": "#e3deed", "surface": "#eeebf5", "surface2": "#e8e4f1", "surface3": "#faf9fd", "border": "#aca0c4", "text": "#1c1430", "muted": "#51476a", "faint": "#766c8e",
                   "accent": "#b00c85", "accent_dim": "#d95fba"},
        "inks": {"line": "#0c8099", "line_hi": "#064a5a", "dark": "#faf8fd", "fill": "#ebe7f3", "fill_hi": "#faf9fd", "title": "#8a0a69"}}},
}
