// GHDaytimeGraph.qml
//
// An hour-of-day activity graph, styled to match GHHeatmap. Each of the 24
// hours of the day is drawn as a bar whose height is proportional to how many
// game sessions played during that hour (a session counts for every hour it
// intersects, aggregated for the given year). Bars are tinted by intensity and
// always show their play count.
//
// Required data format (set via the `model` property):
//   [ { hour: <0..23>, count: <number> }, ... ]
//   All 24 hours should be present (missing hours are treated as zero).
//
// Usage example:
//   GHDaytimeGraph {
//       anchors.fill: parent
//       model: gameManager?.getHourlyPlayDistribution(new Date().getFullYear())
//   }

import QtQuick 2.15
import "../theme"

Item {
    id: root

    // ── Public API ────────────────────────────────────────────────────────────

    // Data: array of { hour: 0..23, count: number }
    property var model: []

    // Year being shown (informational; the data is already year-filtered)
    property int year: new Date().getFullYear()

    // Labels
    property string fontFamily: "Arial"
    property int    fontSize:   11

    // Optional subtle title shown at the top-left
    property string title:      ""
    property color  titleColor: "#6B7280"

    // Colors — empty bar + 4 intensity levels (low → high), GitHub green ramp
    property color emptyColor:       "#2E2E2E"
    property color level1Color:      "#0E4429"
    property color level2Color:      "#006D32"
    property color level3Color:      "#26A641"
    property color level4Color:      "#39D353"
    property color trackColor:       "#2A2A2A"
    property color labelColor:       "#9CA3AF"
    property color hoverBorderColor: "#F9FAFB"

    // Margins — bottom leaves room for the hour labels, top for the title
    property int marginLeft:   10
    property int marginRight:  10
    property int marginTop:    20
    property int marginBottom: 24

    // Geometry
    property int barSpacing: 3
    property int barRadius:  2

    // ── Helpers ───────────────────────────────────────────────────────────────

    onModelChanged:         canvas.requestPaint()
    onYearChanged:          canvas.requestPaint()
    onEmptyColorChanged:    canvas.requestPaint()
    onLevel1ColorChanged:   canvas.requestPaint()
    onLevel2ColorChanged:   canvas.requestPaint()
    onLevel3ColorChanged:   canvas.requestPaint()
    onLevel4ColorChanged:   canvas.requestPaint()
    onTrackColorChanged:    canvas.requestPaint()
    onLabelColorChanged:    canvas.requestPaint()
    onFontSizeChanged:      canvas.requestPaint()
    onBarSpacingChanged:    canvas.requestPaint()
    onMarginLeftChanged:    canvas.requestPaint()
    onMarginRightChanged:   canvas.requestPaint()
    onMarginTopChanged:     canvas.requestPaint()
    onMarginBottomChanged:  canvas.requestPaint()
    // Canvas does not always repaint when revealed after being created hidden
    onVisibleChanged:       if (visible) canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent

        // Layout / data / hover state — populated every paint
        property var _layout:     null
        property var _data:       null   // { counts: [24], levels: [24] }
        property int _hoverIndex: -1

        // Repaint when the item is resized so the bars re-layout to the new size
        onWidthChanged:  requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()

            // ── Bucket the model into 24 hours ────────────────────────────────
            var counts = []
            for (var h = 0; h < 24; ++h)
                counts.push(0)

            var mdl = root.model || []
            for (var i = 0; i < mdl.length; ++i) {
                var entry = mdl[i]
                if (!entry) continue
                var hr = Math.round(entry.hour)
                if (hr >= 0 && hr < 24)
                    counts[hr] = entry.count || 0
            }

            // ── Intensity levels: quartiles among active hours (GitHub style) ─
            var active = []
            for (var a = 0; a < 24; ++a)
                if (counts[a] > 0) active.push(counts[a])
            active.sort(function(x, y) { return x - y })

            var levels = []
            for (var b = 0; b < 24; ++b) {
                if (counts[b] <= 0 || active.length === 0) {
                    levels.push(0)
                    continue
                }
                var rank = 0
                for (var j = 0; j < active.length; ++j) {
                    if (active[j] <= counts[b]) rank = j + 1
                    else break
                }
                levels.push(Math.max(1, Math.min(4, Math.ceil(rank / active.length * 4))))
            }

            canvas._data = { counts: counts, levels: levels }

            // ── Layout ────────────────────────────────────────────────────────
            var spacing = root.barSpacing
            var availW = width  - root.marginLeft - root.marginRight
            var availH = height - root.marginTop  - root.marginBottom

            var barW = Math.max(2, Math.floor((availW - 23 * spacing) / 24))
            var gridW = 24 * barW + 23 * spacing
            var originX = root.marginLeft + Math.max(0, (availW - gridW) / 2)
            var barAreaH = Math.max(4, availH)
            var originY = root.marginTop
            var baselineY = originY + barAreaH

            // Tallest hour defines the scale
            var maxCount = 0
            for (var m = 0; m < 24; ++m)
                if (counts[m] > maxCount) maxCount = counts[m]

            canvas._layout = {
                originX: originX, baselineY: baselineY,
                barW: barW, barAreaH: barAreaH, spacing: spacing, gridW: gridW,
                heights: []
            }

            var levelColors = [root.emptyColor, root.level1Color, root.level2Color,
                               root.level3Color, root.level4Color]

            // ── Bars (height proportional to the busiest hour) ────────────────
            ctx.textAlign = "center"
            ctx.textBaseline = "middle"
            var numberFont = Math.min(root.fontSize, Math.max(8, barW - 4))
            ctx.font = numberFont + "px " + root.fontFamily

            for (var d = 0; d < 24; ++d) {
                var x = originX + d * (barW + spacing)
                var h = maxCount > 0 ? Math.round(counts[d] / maxCount * barAreaH) : 0
                if (counts[d] > 0) h = Math.max(h, 1)
                canvas._layout.heights.push(h)

                // Full-height muted track so the chart reads as one solid block
                ctx.fillStyle = root.trackColor
                ctx.beginPath()
                if (ctx.roundRect)
                    ctx.roundRect(x, originY, barW, barAreaH, root.barRadius)
                else
                    ctx.rect(x, originY, barW, barAreaH)
                ctx.fill()

                if (h <= 0) continue

                var y = baselineY - h
                ctx.fillStyle = levelColors[levels[d]]
                ctx.beginPath()
                if (ctx.roundRect)
                    ctx.roundRect(x, y, barW, h, root.barRadius)
                else
                    ctx.rect(x, y, barW, h)
                ctx.fill()

                // Play count, always shown in the middle of the bar
                if (counts[d] > 0) {
                    ctx.fillStyle = levels[d] <= 2 ? "#EAFFEC" : "#06230F"
                    ctx.fillText(counts[d], x + barW / 2, y + h / 2)
                }
            }

            // ── Hour labels (every 3 hours, along the bottom) ─────────────────
            ctx.font = root.fontSize + "px " + root.fontFamily
            ctx.fillStyle = root.labelColor
            ctx.textAlign = "center"
            ctx.textBaseline = "top"
            for (var t = 0; t < 24; t += 3) {
                var lx = originX + t * (barW + spacing) + barW / 2
                ctx.fillText(t + ":00", lx, baselineY + 5)
            }

            // ── Hover highlight ───────────────────────────────────────────────
            if (canvas._hoverIndex >= 0 && canvas._hoverIndex < 24) {
                var hh = canvas._layout.heights[canvas._hoverIndex]
                if (hh > 0) {
                    var hx = originX + canvas._hoverIndex * (barW + spacing)
                    var hy = baselineY - hh
                    ctx.strokeStyle = root.hoverBorderColor
                    ctx.lineWidth = 1.5
                    ctx.strokeRect(hx - 1.5, hy - 1.5, barW + 3, hh + 3)
                }
            }
        }

        // ── Mouse hover ──────────────────────────────────────────────────────
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true

            onPositionChanged: function(mouse) {
                var hit = _barAt(mouse.x, mouse.y)
                var newIndex = hit ? hit.hour : -1

                if (newIndex !== canvas._hoverIndex) {
                    canvas._hoverIndex = newIndex
                    canvas.requestPaint()
                }

                if (!hit) {
                    tooltip.visible = false
                    return
                }

                var count = canvas._data ? canvas._data.counts[hit.hour] : 0
                tooltip.hourText  = hit.hour + ":00 - " + ((hit.hour + 1) % 24) + ":00"
                tooltip.countText = count + (count === 1 ? " play" : " plays")
                tooltip.visible = true

                // Position next to the hovered bar, clamped to bounds
                var L = canvas._layout
                var bx = L.originX + hit.hour * (L.barW + L.spacing)
                var tx = bx + L.barW + 8
                if (tx + tooltip.width > root.width)
                    tx = bx - tooltip.width - 8
                if (tx < 4) tx = 4
                var ty = Math.max(4, Math.min(mouse.y, root.height - tooltip.height - 4))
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

            function _barAt(mx, my) {
                var L = canvas._layout
                if (!L) return null
                var gx = mx - L.originX
                if (gx < 0) return null
                var idx = Math.floor(gx / (L.barW + L.spacing))
                if (idx < 0 || idx >= 24) return null
                // Ignore the gaps between bars
                if (gx - idx * (L.barW + L.spacing) > L.barW) return null
                // Only the drawn (proportional) part of the bar is interactive
                var h = L.heights[idx]
                if (h <= 0) return null
                if (my < L.baselineY - h || my > L.baselineY) return null
                return { hour: idx }
            }
        }
    }

    // ── Subtle title (top-left) ───────────────────────────────────────────────
    Text {
        x: root.marginLeft
        y: 0
        z: 5
        visible: root.title !== ""
        text: root.title
        color: root.titleColor
        font.pixelSize: 12
        font.family: root.fontFamily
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

        property string hourText:  ""
        property string countText: ""

        width:  ttCol.implicitWidth  + 20
        height: ttCol.implicitHeight + 20

        Column {
            id: ttCol
            anchors.centerIn: parent
            spacing: 4

            Text {
                text: tooltip.hourText
                color: "#9CA3AF"
                font.pixelSize: root.fontSize
                font.family: root.fontFamily
            }
            Text {
                text: tooltip.countText
                color: "#F9FAFB"
                font.pixelSize: root.fontSize
                font.family: root.fontFamily
                font.bold: true
            }
        }
    }
}
