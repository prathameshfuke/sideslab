# Settings for dmgbuild, run by GitHub Actions.
app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
icon_locations = {"SideSlab.app": (160, 215), "Applications": (440, 215)}
background = defines["background"]
icon = defines["icon"]
window_rect = ((200, 200), (600, 400))
default_view = "icon-view"
icon_size = 112
text_size = 13
format = "UDZO"
