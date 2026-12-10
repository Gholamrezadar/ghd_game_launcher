# GHD Game Launcher

An offline launcher for Games and Applications made with Qt and QML.

## Screenshots

### Grid view
![Grid view](demos/grid_view.png)
Poster grid with search and sorting. Uninstalled games show grayscale posters; hover a card for details plus session/edit buttons.

### List view (line chart)
![List view with line charts](demos/list_view_line.png)
Full-width cards with poster, hours and a recent-activity line chart, plus session count and played/added dates.

### List view (bar chart)
![List view with bar charts](demos/list_view_bar.png)
Same list layout with the activity chart shown as bars; the header button switches chart modes.

### Heatmap
![Yearly and daily heatmap](demos/heatmap_view.png)
Yearly playtime heatmap above a daily hours-of-day heatmap, with year picker, cover thumbnails and hover tooltips.

### Add game
![Add game window](demos/add_game.png)
Name, executable and cover image fields with file browsers.

### Auto cover download
![Auto cover download](demos/auto_cover_download.png)
Search Wikipedia from the Add/Edit game window, preview candidate covers, and pick one to save locally.

### Sessions
![Session viewer](demos/sessions_list.png)
Per-game list of every session with start time and duration.

## Features

- Add/Edit/Remove games and applications
- Grid/List view
- Search
- Sorting based on Hours Played, Last Played and install date
- Recent activity chart (line or bar)
- Yearly and daily playtime heatmaps
- Grayscale posters for uninstalled games
- Sessions List Viewer
- Auto cover download from Wikipedia

## TODO

- [x] Auto download covers (Wikipedia)
- [ ] Batch game add (read a JSON file?)
- [ ] Export/Import
- [x] Session List View
- [x] Minor glitches (switching between sort modes, etc.)
- [x] Recent activity chart in the list view

## Building

Just open the project with Qt Creator and build!

Or use the `build.bat` script (Windows):

```bat
build.bat         :: build Release, package into deploy\<date-time>\ and launch it
build.bat --dev   :: build Release only, copy games.db into build\ and launch from there
```

The script expects the Qt MSVC kit at `D:\qt\6.11.0\msvc2022_64` (edit `QT_DIR` at the top of the script to change it).

## Packing (Windows)

`build.bat` does this automatically. Manually: copy the built .exe file to a folder like `deploy/date/`

`cd` to that folder then run this command

```bat
windeployqt GHD_Launcher.exe --qmldir ..\..\ui\
```

Make sure you have Qt bin folder in PATH.

## Credits

- Gholamreza Dar 2026
- LLMs for parts of the project
