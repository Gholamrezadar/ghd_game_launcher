// GHHeatmap.qml
//
// A GitHub-style yearly contribution heatmap (Canvas based).
//
// Required data format (set via the `model` property):
//   [ { timestamp: <Date>, totalHours: <number>,
//       games: [ { name: <string>, hours: <number> }, ... ] }, ... ]
//   Only days with playtime need to be present; the grid always
//   renders the full year. Days should be sorted by date ascending.
//
// Usage example:
//   GHHeatmap {
//       anchors.fill: parent
//       model: gameManager?.getYearlyPlaytimeHeatmap(new Date().getFullYear())
//   }

import QtQuick 2.15
import "../components"
import "../theme"

Item {
    id: root

    // ── Public API ────────────────────────────────────────────────────────────

    // Data: array of { timestamp: Date, totalHours: number, games: [...] }
    property var model: []

    // Year to display
    property int year: new Date().getFullYear()

    // Years offered by the chooser (e.g. from gameManager.getHeatmapYears());
    // the dropdown is hidden when empty
    property var years: []

    readonly property var pickerYears: (years ?? []).slice()

    // When true, active day cells show a thumbnail of that day's top game
    // instead of the intensity colour.
    property bool thumbnails: false

    // Grid geometry, updated after each paint, so sibling views (e.g. the
    // daytime graph) can align to the heatmap's actual chart width.
    readonly property real gridOriginX: canvas._layout ? canvas._layout.originX : 0
    readonly property real gridWidth:   canvas._layout ? canvas._layout.gridW   : 0

    // Labels
    property string fontFamily: "Arial"
    property int    fontSize:   11

    // Optional subtle title shown at the top-left
    property string title:      ""
    property color  titleColor: "#6B7280"

    // Colors — empty cell + 4 intensity levels (low → high), GitHub green ramp
    property color emptyColor:       "#2E2E2E"
    property color level1Color:      "#0E4429"
    property color level2Color:      "#006D32"
    property color level3Color:      "#26A641"
    property color level4Color:      "#39D353"
    property color labelColor:       "#9CA3AF"
    property color hoverBorderColor: "#F9FAFB"

    // Margins — top leaves room for the year chooser, right for the legend
    property int marginLeft:    10
    property int marginRight:   30
    property int marginTop:     44
    property int marginBottom:  10

    // Geometry
    property int cellSpacing:  3
    property int cellRadius:   2
    property int maxCellSize:  18

    // ── Helpers ───────────────────────────────────────────────────────────────

    // Format hours as "2 Hr 35 Min" or "45 Minutes"
    function formatDuration(hours) {
        var totalMinutes = Math.round(hours * 60)
        var h = Math.floor(totalMinutes / 60)
        var m = totalMinutes % 60
        return h > 0 ? h + " Hr " + m + " Min" : m + " Minutes"
    }

    onModelChanged:         canvas.requestPaint()
    onYearChanged:          canvas.requestPaint()
    onEmptyColorChanged:    canvas.requestPaint()
    onLevel1ColorChanged:   canvas.requestPaint()
    onLevel2ColorChanged:   canvas.requestPaint()
    onLevel3ColorChanged:   canvas.requestPaint()
    onLevel4ColorChanged:   canvas.requestPaint()
    onLabelColorChanged:    canvas.requestPaint()
    onFontSizeChanged:      canvas.requestPaint()
    onCellSpacingChanged:   canvas.requestPaint()
    onMarginLeftChanged:    canvas.requestPaint()
    onMarginRightChanged:   canvas.requestPaint()
    onMarginTopChanged:     canvas.requestPaint()
    onMarginBottomChanged:  canvas.requestPaint()
    onThumbnailsChanged:    thumbIcon.requestPaint()
    // Canvas does not always repaint when revealed after being created hidden
    onVisibleChanged:       if (visible) canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent

        // Layout / data / hover state — populated every paint
        property var _layout:     null
        property var _data:       null   // { byKey: {...}, levels: {...} }
        property int _hoverIndex: -1

        // Repaint when the item is resized so the grid re-layouts to the new size
        onWidthChanged:  requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()

            var year  = root.year
            var jan1  = new Date(year, 0, 1)
            var offset = jan1.getDay()   // 0 = Sunday
            // Rows start on Saturday (top) and end on Friday (bottom)
            var satOffset = (offset + 1) % 7
            var daysInYear = Math.round((Date.UTC(year + 1, 0, 1) - Date.UTC(year, 0, 1)) / 86400000)
            var weeks = Math.ceil((daysInYear + satOffset) / 7)

            // ── Index model data by date ──────────────────────────────────────
            var byKey = {}
            var activeHours = []
            var mdl = root.model || []
            for (var i = 0; i < mdl.length; ++i) {
                var entry = mdl[i]
                if (!entry || !entry.timestamp) continue
                var d = entry.timestamp
                var key = d.getFullYear() + "-" + d.getMonth() + "-" + d.getDate()
                byKey[key] = entry
                activeHours.push(entry.totalHours || 0)
            }
            activeHours.sort(function(a, b) { return a - b })

            // ── Intensity levels: quartiles among active days (GitHub style) ──
            var levels = {}
            for (var k in byKey) {
                var h = byKey[k].totalHours || 0
                if (h <= 0 || activeHours.length === 0) {
                    levels[k] = 0
                    continue
                }
                var rank = 0
                for (var j = 0; j < activeHours.length; ++j) {
                    if (activeHours[j] <= h) rank = j + 1
                    else break
                }
                levels[k] = Math.max(1, Math.min(4, Math.ceil(rank / activeHours.length * 4)))
            }

            canvas._data = { byKey: byKey, levels: levels }

            // ── Layout ────────────────────────────────────────────────────────
            var spacing = root.cellSpacing
            var availW = width  - root.marginLeft - root.marginRight
            var availH = height - root.marginTop  - root.marginBottom

            var cell = Math.min(
                Math.floor((availW - (weeks - 1) * spacing) / weeks),
                Math.floor((availH - 6 * spacing) / 7)
            )
            cell = Math.max(4, Math.min(cell, root.maxCellSize))

            var gridW = weeks * cell + (weeks - 1) * spacing
            var gridH = 7 * cell + 6 * spacing
            var originX = root.marginLeft + Math.max(0, (availW - gridW) / 2)
            var originY = root.marginTop   // top-aligned: more charts stack below

            canvas._layout = {
                originX: originX, originY: originY,
                gridW: gridW, gridH: gridH,
                cell: cell, spacing: spacing,
                weeks: weeks, satOffset: satOffset,
                daysInYear: daysInYear, year: year
            }

            var levelColors = [root.emptyColor, root.level1Color, root.level2Color,
                               root.level3Color, root.level4Color]

            // ── Month labels ──────────────────────────────────────────────────
            ctx.font = root.fontSize + "px " + root.fontFamily
            ctx.fillStyle = root.labelColor
            ctx.textAlign = "left"
            ctx.textBaseline = "bottom"
            var lastLabelX = -Infinity
            for (var m = 0; m < 12; ++m) {
                var firstDayIndex = Math.round((Date.UTC(year, m, 1) - Date.UTC(year, 0, 1)) / 86400000)
                var mCol = Math.floor((firstDayIndex + satOffset) / 7)
                var mx = originX + mCol * (cell + spacing)
                if (mx - lastLabelX >= 30) {
                    ctx.fillText(new Date(year, m, 1).toLocaleDateString(Qt.locale(), "MMM"), mx, originY - 5)
                    lastLabelX = mx
                }
            }

            // ── Cells ─────────────────────────────────────────────────────────
            for (var dayIndex = 0; dayIndex < daysInYear; ++dayIndex) {
                var col = Math.floor((dayIndex + satOffset) / 7)
                var row = (dayIndex + satOffset) % 7
                var x = originX + col * (cell + spacing)
                var y = originY + row * (cell + spacing)

                var cellDate = new Date(year, 0, 1 + dayIndex)
                var cellKey = cellDate.getFullYear() + "-" + cellDate.getMonth() + "-" + cellDate.getDate()
                var level = levels[cellKey] || 0

                ctx.fillStyle = levelColors[level]
                ctx.beginPath()
                if (ctx.roundRect)
                    ctx.roundRect(x, y, cell, cell, root.cellRadius)
                else
                    ctx.rect(x, y, cell, cell)
                ctx.fill()
            }

            // ── Legend (vertical color scale, right side) ─────────────────────
            var swatch = Math.min(cell, 14)
            var legendTotalH = 4 * swatch + 3 * spacing
            var legendY = originY + Math.max(0, (gridH - legendTotalH) / 2)
            var legendX = originX + gridW + 10   // hugs the chart's right edge

            ctx.font = root.fontSize + "px " + root.fontFamily
            ctx.fillStyle = root.labelColor
            ctx.textAlign = "center"

            ctx.textBaseline = "bottom"
            ctx.fillText("More", legendX + swatch / 2, legendY - 4)

            for (var li = 0; li < 4; ++li) {
                var ly = legendY + li * (swatch + spacing)
                ctx.fillStyle = levelColors[4 - li]   // brightest on top
                ctx.beginPath()
                if (ctx.roundRect)
                    ctx.roundRect(legendX, ly, swatch, swatch, root.cellRadius)
                else
                    ctx.rect(legendX, ly, swatch, swatch)
                ctx.fill()
            }

            ctx.textBaseline = "top"
            ctx.fillText("Less", legendX + swatch / 2, legendY + legendTotalH + 4)

            // ── Hover highlight ───────────────────────────────────────────────
            if (canvas._hoverIndex >= 0 && canvas._hoverIndex < daysInYear) {
                var hCol = Math.floor((canvas._hoverIndex + satOffset) / 7)
                var hRow = (canvas._hoverIndex + satOffset) % 7
                var hx = originX + hCol * (cell + spacing)
                var hy = originY + hRow * (cell + spacing)
                ctx.strokeStyle = root.hoverBorderColor
                ctx.lineWidth = 1.5
                ctx.strokeRect(hx - 1.5, hy - 1.5, cell + 3, cell + 3)
            }
        }

        // ── Mouse hover ──────────────────────────────────────────────────────
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true

            onPositionChanged: function(mouse) {
                var hit = _cellAt(mouse.x, mouse.y)
                var newIndex = hit ? hit.dayIndex : -1

                if (newIndex !== canvas._hoverIndex) {
                    canvas._hoverIndex = newIndex
                    canvas.requestPaint()
                }

                if (!hit) {
                    tooltip.visible = false
                    return
                }

                var L = canvas._layout
                var cellDate = new Date(L.year, 0, 1 + hit.dayIndex)
                var key = cellDate.getFullYear() + "-" + cellDate.getMonth() + "-" + cellDate.getDate()
                var entry = canvas._data ? canvas._data.byKey[key] : null

                tooltip.entry     = entry
                tooltip.dateText  = cellDate.toLocaleDateString(Qt.locale(), "MMM d, yyyy")
                tooltip.totalText = entry
                    ? "Total: " + root.formatDuration(entry.totalHours || 0)
                    : "No playtime"
                tooltip.visible = true

                // Position next to the hovered cell, clamped to bounds
                var cellX = L.originX + hit.col * (L.cell + L.spacing)
                var cellY = L.originY + hit.row * (L.cell + L.spacing)
                var tx = cellX + L.cell + 8
                if (tx + tooltip.width > root.width)
                    tx = cellX - tooltip.width - 8
                if (tx < 4) tx = 4
                var ty = cellY
                if (ty + tooltip.height > root.height) ty = root.height - tooltip.height - 4
                if (ty < 4) ty = 4
                tooltip.x = tx
                tooltip.y = ty
            }

            onExited: function() {
                tooltip.visible = false
                if (canvas._hoverIndex !== -1) {
                    canvas._hoverIndex = -1
                    canvas.requestPaint()
                }
            }

            function _cellAt(mx, my) {
                var L = canvas._layout
                if (!L) return null
                var gx = mx - L.originX
                var gy = my - L.originY
                if (gx < 0 || gy < 0) return null
                var col = Math.floor(gx / (L.cell + L.spacing))
                var row = Math.floor(gy / (L.cell + L.spacing))
                if (col >= L.weeks || row >= 7) return null
                // Ignore the gaps between cells
                if (gx - col * (L.cell + L.spacing) > L.cell) return null
                if (gy - row * (L.cell + L.spacing) > L.cell) return null
                var dayIndex = col * 7 + row - L.satOffset
                if (dayIndex < 0 || dayIndex >= L.daysInYear) return null
                return { col: col, row: row, dayIndex: dayIndex }
            }
        }
    }

    // ── Subtle title (top-left) ───────────────────────────────────────────────
    Text {
        x: canvas._layout ? Math.max(root.marginLeft, canvas._layout.originX) : root.marginLeft
        y: 0
        z: 5
        visible: root.title !== ""
        text: root.title
        color: root.titleColor
        font.pixelSize: 12
        font.family: root.fontFamily
    }

    // ── Thumbnail overlay (replaces active day colours with top-game posters) ─
    Item {
        id: thumbOverlay
        anchors.fill: parent
        z: 1
        visible: root.thumbnails
        enabled: false   // let hover pass through to the heatmap MouseArea

        Repeater {
            model: root.model
            delegate: Item {
                id: thumbCell

                readonly property var _entry: modelData
                readonly property var _topGame: (_entry && _entry.games
                                                 && _entry.games.length > 0)
                                                ? _entry.games[0] : null
                readonly property var _L: canvas._layout
                readonly property int _dayIndex: {
                    if (!_entry || !_entry.timestamp || !_L) return -1
                    var d = _entry.timestamp
                    return Math.round((Date.UTC(d.getFullYear(), d.getMonth(), d.getDate())
                                       - Date.UTC(_L.year, 0, 1)) / 86400000)
                }
                readonly property int _col: _L ? Math.floor((_dayIndex + _L.satOffset) / 7) : 0
                readonly property int _row: _L ? ((_dayIndex + _L.satOffset) % 7) : 0

                visible: _topGame !== null && (_topGame.posterUrl ?? "") !== ""
                         && _L !== null && _dayIndex >= 0 && _dayIndex < _L.daysInYear
                x: _L ? _L.originX + _col * (_L.cell + _L.spacing) : 0
                y: _L ? _L.originY + _row * (_L.cell + _L.spacing) : 0
                width: _L ? _L.cell : 0
                height: _L ? _L.cell : 0

                RoundedImage {
                    anchors.fill: parent
                    radius: root.cellRadius
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    smooth: true
                    source: {
                        var url = thumbCell._topGame ? (thumbCell._topGame.posterUrl ?? "") : ""
                        if (url === "") return ""
                        return url.startsWith("file:///") ? url : "file:///" + url
                    }
                }
            }
        }
    }

    // ── Year chooser (plain text + triangle, follows the chart's top-right) ───
    MouseArea {
        // Catches clicks outside the open list to close it
        anchors.fill: parent
        z: 15
        visible: yearList.visible
        onClicked: yearList.visible = false
    }

    Item {
        id: yearChooser
        z: 16
        visible: pickerYears.length > 0
        width: chooserRow.width
        height: chooserRow.height
        // Sit above the heatmap cells, shifted left of the legend by ~2 day blocks
        x: canvas._layout
           ? Math.max(root.marginLeft, canvas._layout.originX + canvas._layout.gridW
                        - width - 0.3 * (canvas._layout.cell + canvas._layout.spacing))
           : 0
        y: 0

        Row {
            id: chooserRow
            spacing: 8

            Text {
                text: root.year
                color: chooserHover.hovered ? "#ffffff" : Theme.toolButtonIconColor
                font.pixelSize: 12
                anchors.verticalCenter: parent.verticalCenter
            }

            Canvas {
                id: chooserTriangle
                width: 10
                height: 6
                anchors.verticalCenter: parent.verticalCenter
                onPaint: {
                    var ctx = getContext("2d")
                    ctx.reset()
                    ctx.fillStyle = chooserHover.hovered ? "#ffffff" : Theme.toolButtonIconColor
                    ctx.beginPath()
                    ctx.moveTo(0, 0)
                    ctx.lineTo(10, 0)
                    ctx.lineTo(5, 6)
                    ctx.closePath()
                    ctx.fill()
                }
            }
        }

        HoverHandler {
            id: chooserHover
            cursorShape: "PointingHandCursor"
            onHoveredChanged: chooserTriangle.requestPaint()
        }

        MouseArea {
            anchors.fill: parent
            onClicked: yearList.visible = !yearList.visible
        }
    }

    // ── Thumbnail-mode toggle (sits just left of the year chooser) ───────────
    Item {
        id: thumbToggle
        z: 16
        visible: yearChooser.visible
        width: 24
        height: 18
        x: yearChooser.x - width - 8
        y: yearChooser.y + yearChooser.height / 2 - height / 2

        Rectangle {
            anchors.fill: parent
            radius: 4
            color: root.thumbnails
                   ? Qt.rgba(0.204, 0.596, 0.859, 0.22)
                   : (toggleHover.hovered ? Theme.toolButtonHoveredColor : "transparent")
            border.width: 1
            border.color: root.thumbnails ? "#3498db" : "transparent"
        }

        Canvas {
            id: thumbIcon
            anchors.centerIn: parent
            width: 14
            height: 14
            onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                ctx.strokeStyle = root.thumbnails
                                  ? "#3498db"
                                  : (toggleHover.hovered ? "#ffffff" : Theme.toolButtonIconColor)
                ctx.lineWidth = 1.2
                // Picture frame
                ctx.strokeRect(1.5, 2.5, 11, 9)
                // Sun
                ctx.beginPath()
                ctx.arc(4.5, 5.5, 1.1, 0, Math.PI * 2)
                ctx.stroke()
                // Mountains
                ctx.beginPath()
                ctx.moveTo(2.5, 10.5)
                ctx.lineTo(6, 6.5)
                ctx.lineTo(8, 9)
                ctx.lineTo(9.5, 7.5)
                ctx.lineTo(11.5, 10.5)
                ctx.stroke()
            }
        }

        HoverHandler {
            id: toggleHover
            cursorShape: "PointingHandCursor"
            onHoveredChanged: thumbIcon.requestPaint()
        }
        MouseArea {
            anchors.fill: parent
            onClicked: root.thumbnails = !root.thumbnails
        }
    }

    Rectangle {
        id: yearList
        visible: false
        z: 20
        x: yearChooser.x + yearChooser.width - width
        y: yearChooser.height + 6
        width: yearCol.implicitWidth + 12
        height: yearCol.implicitHeight + 8
        radius: 6
        color: "#2c2c2c"
        border.color: "#444444"
        border.width: 1

        Column {
            id: yearCol
            anchors.centerIn: parent

            Repeater {
                model: pickerYears
                delegate: Rectangle {
                    width: 64
                    height: 26
                    radius: 4
                    color: itemHover.hovered ? "#3d3d3d" : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: modelData
                        color: modelData === root.year
                               ? (itemHover.hovered ? "#5fc0ff" : "#3498db")
                               : "#ffffff"
                        font.pixelSize: 12
                    }

                    HoverHandler {
                        id: itemHover
                        cursorShape: "PointingHandCursor"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            root.year = modelData
                            yearList.visible = false
                        }
                    }
                }
            }
        }
    }

    // ── Tooltip overlay ───────────────────────────────────────────────────────
    Rectangle {
        id: tooltip
        visible: false
        z: 10
        color: Theme.searchBarColor
        radius: 4
        border.color: Qt.rgba(1, 1, 1, 0.15)
        border.width: 1
        opacity: 0.95

        property var    entry:     null
        property string dateText:  ""
        property string totalText: ""

        width:  ttCol.implicitWidth  + 20
        height: ttCol.implicitHeight + 20

        Column {
            id: ttCol
            anchors.centerIn: parent
            spacing: 4

            Text {
                text: tooltip.dateText
                color: "#9CA3AF"
                font.pixelSize: root.fontSize
                font.family: root.fontFamily
            }
            Text {
                text: tooltip.totalText
                color: "#F9FAFB"
                font.pixelSize: root.fontSize
                font.family: root.fontFamily
                font.bold: true
            }
            Repeater {
                model: tooltip.entry ? tooltip.entry.games : []
                delegate: Row {
                    spacing: 8

                    // Game thumbnail — smoothed + slightly blurred, rounded
                    RoundedImage {
                        width: 32
                        height: 32
                        radius: 4
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        blurAmount: 0.3
                        blurRadius: 6
                        source: (modelData.posterUrl ?? "") !== ""
                                ? (modelData.posterUrl.startsWith("file:///")
                                   ? modelData.posterUrl
                                   : "file:///" + modelData.posterUrl)
                                : ""
                        visible: (modelData.posterUrl ?? "") !== ""
                    }

                    Column {
                        spacing: 1
                        anchors.verticalCenter: parent.verticalCenter

                        Text {
                            text: modelData.name
                            color: "#F9FAFB"
                            font.pixelSize: root.fontSize
                            font.family: root.fontFamily
                            width: Math.min(implicitWidth, 220)
                            elide: Text.ElideRight
                        }
                        Text {
                            text: root.formatDuration(modelData.hours || 0)
                                  + ((modelData.firstStartSec ?? 0) > 0
                                     ? " | " + Qt.formatTime(new Date(modelData.firstStartSec * 1000), "HH:mm")
                                     : "")
                            color: "#9CA3AF"
                            font.pixelSize: root.fontSize
                            font.family: root.fontFamily
                        }
                    }
                }
            }
        }
    }
}