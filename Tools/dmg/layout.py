"""How the disk image's window looks. Only needed when that changes, as release.sh copies the
finished files. From the top of the repository, without Finder or its permissions:

  swift Tools/dmg/background.swift Tools/dmg/background.tiff
  dmgbuild -s Tools/dmg/layout.py -D app="<some Time Blocks.app>" "Time Blocks" /tmp/layout.dmg
  hdiutil attach -nobrowse /tmp/layout.dmg
  cp "/Volumes/Time Blocks/.DS_Store" Tools/dmg/DS_Store
"""
# The volume has to have the same name as in release.sh, where the window looks for the picture.
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
background = "Tools/dmg/background.tiff"

# With the title bar. Some people also have bars at the bottom, which Finder decides, so there is
# room for those.
window_rect = ((300, 300), (560, 352))
default_view = "icon-view"
show_toolbar = show_sidebar = show_status_bar = show_pathbar = show_tab_view = False

icon_size = 128
text_size = 13
# The middle of each icon.
icon_locations = {
    "Time Blocks.app": (140, 140),
    "Applications": (420, 140),
    # Out of sight for those who let Finder show hidden files.
    ".background.tiff": (140, 900),
    ".DS_Store": (420, 900),
}
