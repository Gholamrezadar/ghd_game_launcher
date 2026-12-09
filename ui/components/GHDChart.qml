// GHDChart.qml
//
// A reusable time-series chart component supporting line and bar modes.
//
// Required data format (set via the `model` property):
//   [ { timestamp: <Date>, value: <number> }, ... ]
//
// Usage example:
//   GHDChart {
//       anchors.fill: parent
//       model:        myDataArray
//       plotMode:     GHDChart.PlotMode.Bar
//       title:        "Daily Playtime"
//       yUnit:        "Hours"
//       yMax:         10
//   }

import QtQuick 2.15

Item {
    id: root

    // ── Public API ────────────────────────────────────────────────────────────

    // Data: array of { timestamp: Date, value: number }
    property var model: []

    // Plot style
    enum PlotMode { Line, Bar }
    property int plotMode: GHDChart.PlotMode.Line

    // Labels
    property string title:      "Trend"
    property string yUnit:      ""
    property string xUnit:      "days ago"   // used in x-axis labels

    // Y axis — leave yMax as 0 to auto-scale
    property real yMin:         0
    property real yMax:         0            // 0 = auto
    property real yTickStep:    0            // 0 = auto (targets ~5 ticks)
    property int  yDecimals:    0

    // X axis — how many tick labels to show (evenly spaced)
    property int  xTickCount:   7
    // X axis — label skipping: 0=show all, 1=show every 2nd, 4=show every 5th
    // When >=0, this overrides xTickCount behavior
    property int xTicksInterval: 0
    // X axis label rotation in degrees (0 = horizontal, -45 = tilted up-left)
    property real tickRotation: 0
    // X axis label format hint: "days" (default) or "date"
    // Use "date" when the range spans many weeks / full history
    property string xLabelFormat: "days"

    // Margins
    property int marginLeft:    70
    property int marginRight:   30
    property int marginTop:     48
    property int marginBottom:  60

    // Colors
    property color bgColor:         "transparent"
    property color gridColor:       "#1F2937"
    property color axisColor:       "#6B7280"
    property color tickLabelColor:  "#9CA3AF"
    property color titleColor:      "#F9FAFB"
    property color seriesColor:     "#3B82F6"
    property color seriesHoverColor:"#60A5FA"
    property color tooltipBg:       "#1F2937"
    property color tooltipBorder:   "#374151"
    property color tooltipText:     "#F9FAFB"

    // Geometry
    property int  lineWidth:    3
    property int  dotRadius:    4
    property real barFillRatio: 0.6          // 0..1, fraction of slot used by bar
    property int  barMinWidth:  2
    property real barMaxWidth: 32   // cap in pixels; 0 = no cap

    // Fonts
    property string fontFamily: "Arial"
    property int    fontSize:   12
    property int    titleSize:  18

    // ── Internals ─────────────────────────────────────────────────────────────

    // Repaints whenever any visual property changes
    onModelChanged:           canvas.requestPaint()
    onPlotModeChanged:        canvas.requestPaint()
    onTitleChanged:           canvas.requestPaint()
    onYUnitChanged:           canvas.requestPaint()
    onXUnitChanged:           canvas.requestPaint()
    onYMinChanged:            canvas.requestPaint()
    onYMaxChanged:            canvas.requestPaint()
    onYTickStepChanged:       canvas.requestPaint()
    onYDecimalsChanged:       canvas.requestPaint()
    onXTickCountChanged:      canvas.requestPaint()
    onMarginLeftChanged:      canvas.requestPaint()
    onMarginRightChanged:     canvas.requestPaint()
    onMarginTopChanged:       canvas.requestPaint()
    onMarginBottomChanged:    canvas.requestPaint()
    onBgColorChanged:         canvas.requestPaint()
    onGridColorChanged:       canvas.requestPaint()
    onAxisColorChanged:       canvas.requestPaint()
    onTickLabelColorChanged:  canvas.requestPaint()
    onTitleColorChanged:      canvas.requestPaint()
    onSeriesColorChanged:     canvas.requestPaint()
    onSeriesHoverColorChanged:canvas.requestPaint()
    onLineWidthChanged:       canvas.requestPaint()
    onDotRadiusChanged:       canvas.requestPaint()
    onBarFillRatioChanged:    canvas.requestPaint()
    onBarMinWidthChanged:     canvas.requestPaint()
    onXTicksIntervalChanged: canvas.requestPaint()
    onTickRotationChanged: canvas.requestPaint()

    Connections {
        target: gameManager
        function onGamesChanged() {
            canvas.requestPaint()
        }
    }

    Connections {
        target: gameManager
        function onDisplayGamesChanged() {
            canvas.requestPaint()
        }
    }

    // ── Helper: draw rotated label ────────────────────────────────
    function drawRotatedLabel(ctx, text, x, y, rotationDeg, align, color, font) {
        ctx.save()
        ctx.fillStyle = color
        ctx.font = font
        ctx.textAlign = align
        ctx.textBaseline = "top"  // anchor at top for predictable rotation
        
        ctx.translate(x, y)
        ctx.rotate(rotationDeg * Math.PI / 180)
        ctx.fillText(text, 0, 0)
        ctx.restore()
    }

    Canvas {
        id: canvas
        anchors.fill: parent

        // Hit-test cache — populated every paint
        property var _hitCache: []   // line: {x,y,r,…}  bar: {x,y,w,h,cx,cy,…}

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()

            // ── Background ───────────────────────────────────────────────────
            ctx.fillStyle = root.bgColor
            ctx.fillRect(0, 0, width, height)

            if (!root.model || root.model.length === 0) return

            var pts = root.model.map(p => ({ x: p.timestamp, y: p.value }))

            // ── Resolve axis ranges ──────────────────────────────────────────
            var minX = Math.min.apply(null, pts.map(p => p.x.getTime()))
            var maxX = Math.max.apply(null, pts.map(p => p.x.getTime()))
            if (minX === maxX) { minX -= 86400000; maxX += 86400000 }

            var dataMin = Math.min.apply(null, pts.map(p => p.y))
            var dataMax = Math.max.apply(null, pts.map(p => p.y))

            var resolvedYMin = root.yMin
            var resolvedYMax = (root.yMax > 0) ? root.yMax : _niceMax(dataMax)
            if (resolvedYMax <= resolvedYMin) resolvedYMax = resolvedYMin + 1

            var resolvedStep = (root.yTickStep > 0)
                ? root.yTickStep
                : _niceStep(resolvedYMin, resolvedYMax, 5)

            var cW = width  - root.marginLeft - root.marginRight
            var cH = height - root.marginTop  - root.marginBottom

            // ── Mapping helpers ──────────────────────────────────────────────
            var slotMs = pts.length > 1 ? (maxX - minX) / (pts.length - 1) : 86400000
            var padMs  = slotMs * 0.5

            function mapX(t) {
                return root.marginLeft + (t - (minX - padMs)) / ((maxX + padMs) - (minX - padMs)) * cW
            }
            function mapY(v) {
                return height - root.marginBottom
                    - (v - resolvedYMin) / (resolvedYMax - resolvedYMin) * cH
            }

            var baseY = height - root.marginBottom

            // ── Y grid + labels ──────────────────────────────────────────────
            ctx.font = root.fontSize + "px " + root.fontFamily
            ctx.textAlign = "right"

            for (var yv = resolvedYMin; yv <= resolvedYMax + resolvedStep * 0.01; yv += resolvedStep) {
                var gy = mapY(yv)

                ctx.strokeStyle = root.gridColor
                ctx.lineWidth = 1
                ctx.beginPath()
                ctx.moveTo(root.marginLeft, gy)
                ctx.lineTo(width - root.marginRight, gy)
                ctx.stroke()

                ctx.fillStyle = root.tickLabelColor
                var label = yv.toFixed(root.yDecimals)
                if (root.yUnit) label += " " + root.yUnit
                ctx.fillText(label, root.marginLeft - 8, gy + 4)
            }

            // ── X axis ticks + labels ────────────────────────────────────────
            var spanMs  = maxX - minX
            var spanDay = spanMs / 86400000
            // Anchor to today's local midnight: data timestamps are midnight-based,
            // so "Today"/"N days ago" must be measured from the real current date,
            // not from the last data point (which may be days old).
            var todayMid = new Date()
            todayMid.setHours(0, 0, 0, 0)
            var nowMs = todayMid.getTime()

            // Auto-thinning: measure the widest label this range can produce
            // and derive the minimum tick spacing needed to avoid overlap
            ctx.font = root.fontSize + "px " + root.fontFamily
            var maxDaysAgo = Math.max(0, Math.round((nowMs - minX) / 86400000))
            var sampleLabel = (root.xLabelFormat === "date")
                ? "Sep 11"
                : maxDaysAgo + " " + root.xUnit
            var labelW  = ctx.measureText(sampleLabel).width + 12
            var slotPx  = pts.length > 1 ? cW / (pts.length - 1) : cW
            var minStep = Math.max(1, Math.ceil(labelW / slotPx))

            // ── X axis ticks + labels ────────────────────────────────────────
            ctx.textAlign = "center"

            if (root.xTicksInterval >= 0 && pts.length > 0) {
                // Label by data-point index with skipping, thinned further if crowded
                var step = Math.max(root.xTicksInterval + 1, minStep)  // 0→1 (all), 1→2 (every 2nd), 4→5 (every 5th)
                
                for (var i = 0; i < pts.length; i += step) {
                    var tMs = pts[i].x.getTime()
                    var tx  = mapX(tMs)
                    var daysFromEnd = Math.round((nowMs - tMs) / 86400000)

                    // Tick mark
                    ctx.strokeStyle = axisColor
                    ctx.lineWidth   = 1
                    ctx.beginPath()
                    ctx.moveTo(tx, baseY)
                    ctx.lineTo(tx, baseY + 5)
                    ctx.stroke()

                    // Label
                    ctx.fillStyle = root.tickLabelColor
                    var xLabel
                    if (root.xLabelFormat === "date") {
                        var d = new Date(tMs)
                        xLabel = (daysFromEnd === 0) ? "Today"
                               : d.toLocaleDateString(Qt.locale(), "MMM d")
                    } else {
                        xLabel = (daysFromEnd === 0) ? "Today"
                               : (spanDay <= 1) ? daysFromEnd + "h ago"
                               : daysFromEnd + " " + root.xUnit
                    }
                    ctx.fillText(xLabel, tx, baseY + root.fontSize + 6)

                }
            } else {
                // Fallback: original time-based spacing via xTickCount, thinned if crowded
                var tickCount = Math.min(root.xTickCount, Math.max(1, Math.floor(cW / labelW)))
                for (var ti = 0; ti <= tickCount; ++ti) {
                    var frac   = ti / tickCount
                    var tMs    = minX + frac * spanMs
                    var tx     = mapX(tMs)
                    var daysFromEnd = Math.round((nowMs - tMs) / 86400000)

                    ctx.strokeStyle = axisColor
                    ctx.lineWidth   = 1
                    ctx.beginPath()
                    ctx.moveTo(tx, baseY)
                    ctx.lineTo(tx, baseY + 5)
                    ctx.stroke()

                    ctx.fillStyle = root.tickLabelColor
                    var xLabel
                    if (root.xLabelFormat === "date") {
                        var d = new Date(tMs)
                        xLabel = (daysFromEnd === 0) ? "Today"
                               : d.toLocaleDateString(Qt.locale(), "MMM d")
                    } else {
                        xLabel = (daysFromEnd === 0) ? "Today"
                               : (spanDay <= 1) ? daysFromEnd + "h ago"
                               : daysFromEnd + " " + root.xUnit
                    }
                    ctx.fillText(xLabel, tx, baseY + root.fontSize + 6)
                }
            }

            // ── Axes ─────────────────────────────────────────────────────────
            ctx.strokeStyle = root.axisColor
            ctx.lineWidth   = 2
            ctx.beginPath()
            ctx.moveTo(root.marginLeft, root.marginTop)
            ctx.lineTo(root.marginLeft, baseY)
            ctx.lineTo(width - root.marginRight, baseY)
            ctx.stroke()

            // ── Series ───────────────────────────────────────────────────────
            canvas._hitCache = []

            if (root.plotMode === GHDChart.PlotMode.Bar) {
                var slotW = pts.length > 1 ? cW / (pts.length - 1) : cW
                var bW = Math.max(root.barMinWidth, slotW * root.barFillRatio)
                if (root.barMaxWidth > 0) bW = Math.min(bW, root.barMaxWidth)

                for (let i = 0; i < pts.length; ++i) {
                    var bcx = mapX(pts[i].x.getTime())
                    var bx  = bcx - bW / 2
                    var by  = mapY(pts[i].y)
                    var bh  = baseY - by

                    _drawBar(ctx, bx, by, bW, bh, root.seriesColor)

                    canvas._hitCache.push({
                        kind: "bar",
                        x: bx, y: by, w: bW, h: bh,
                        cx: bcx, cy: by,
                        value: pts[i].y, date: pts[i].x
                    })
                }
            } else {
                // Line: ignore days with no playtime, then connect the played
                // days to each other with straight segments and dots.
                var linePts = pts.filter(function(p) { return p.y > 0 })

                ctx.strokeStyle = root.seriesColor
                ctx.lineWidth   = root.lineWidth
                ctx.lineJoin    = "round"
                ctx.lineCap     = "round"

                for (let i = 1; i < linePts.length; ++i) {
                    ctx.beginPath()
                    ctx.moveTo(mapX(linePts[i-1].x.getTime()), mapY(linePts[i-1].y))
                    ctx.lineTo(mapX(linePts[i  ].x.getTime()), mapY(linePts[i  ].y))
                    ctx.stroke()
                }

                ctx.fillStyle = root.seriesColor
                for (let i = 0; i < linePts.length; ++i) {
                    var lx = mapX(linePts[i].x.getTime())
                    var ly = mapY(linePts[i].y)

                    ctx.beginPath()
                    ctx.arc(lx, ly, root.dotRadius, 0, Math.PI * 2)
                    ctx.fill()

                    canvas._hitCache.push({
                        kind: "dot",
                        x: lx, y: ly, r: root.dotRadius + 4,
                        value: linePts[i].y, date: linePts[i].x
                    })
                }
            }

            // ── Title ────────────────────────────────────────────────────────
            ctx.fillStyle  = root.titleColor
            ctx.font       = "bold " + root.titleSize + "px " + root.fontFamily
            ctx.textAlign  = "left"
            ctx.fillText(root.title, root.marginLeft, root.marginTop - 10)
        }

        // ── Private helpers ──────────────────────────────────────────────────

        function _drawBar(ctx, x, y, w, h, color) {
            ctx.fillStyle = color
            ctx.beginPath()
            if (ctx.roundRect)
                ctx.roundRect(x, y, w, h, [3, 3, 0, 0])
            else
                ctx.rect(x, y, w, h)
            ctx.fill()
        }

        function _niceMax(v) {
            if (v <= 0) return 1
            var mag  = Math.pow(10, Math.floor(Math.log10(v)))
            var nice = [1, 2, 2.5, 5, 10]
            for (var i = 0; i < nice.length; ++i)
                if (nice[i] * mag >= v) return nice[i] * mag
            return 10 * mag
        }

        function _niceStep(lo, hi, targetTicks) {
            var raw  = (hi - lo) / targetTicks
            var mag  = Math.pow(10, Math.floor(Math.log10(raw)))
            var nice = [1, 2, 2.5, 5, 10]
            for (var i = 0; i < nice.length; ++i)
                if (nice[i] * mag >= raw) return nice[i] * mag
            return 10 * mag
        }

        // ── Mouse hover ──────────────────────────────────────────────────────
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true

            onPositionChanged: function(mouse){
                tooltip.visible = false
                canvas.requestPaint()

                var hit = _findHit(mouse.x, mouse.y)
                if (!hit) return

                // Highlight hovered element
                var ctx = canvas.getContext("2d")
                if (hit.kind === "bar") {
                    canvas._drawBar(ctx, hit.x, hit.y, hit.w, hit.h,
                                    root.seriesHoverColor)
                } else {
                    ctx.fillStyle = root.seriesHoverColor
                    ctx.beginPath()
                    ctx.arc(hit.x, hit.y, root.dotRadius + 2, 0, Math.PI * 2)
                    ctx.fill()
                }

                // Format duration as "2 h 35 min" or "45 min"
                var totalMinutes = Math.round(hit.value * 60)
                var hours        = Math.floor(totalMinutes / 60)
                var minutes      = totalMinutes % 60
                var durationText = (hours > 0)
                    ? hours + " Hr " + minutes + " Min"
                    : minutes + " Minutes"

                tooltip.x    = _clampTooltipX(hit.cx ?? hit.x)
                tooltip.y    = (hit.cy ?? hit.y) - tooltip.height - 6
                // Format date as DD/MM/YYYY
                var d    = hit.date
                var day  = String(d.getDate()).padStart(2, "0")
                var mon  = String(d.getMonth() + 1).padStart(2, "0")
                var year = d.getFullYear()
                var dateText = day + "/" + mon + "/" + year

                tooltip.text = durationText + " (" + dateText + ")"
                tooltip.visible = true
            }

            onExited: function() {
                tooltip.visible = false
                canvas.requestPaint()
            }

            function _findHit(mx, my) {
                var cache = canvas._hitCache
                for (var i = 0; i < cache.length; ++i) {
                    var p = cache[i]
                    if (p.kind === "bar") {
                        if (mx >= p.x && mx <= p.x + p.w &&
                            my >= p.y && my <= p.y + p.h)
                            return p
                    } else {
                        var dx = mx - p.x, dy = my - p.y
                        if (dx*dx + dy*dy <= p.r * p.r)
                            return p
                    }
                }
                return null
            }

            function _clampTooltipX(cx) {
                var tx = cx + 10
                var maxTx = canvas.width - tooltip.width - 4
                return Math.min(tx, maxTx)
            }
        }
    }

    // ── Tooltip overlay ───────────────────────────────────────────────────────
    Rectangle {
        id: tooltip
        visible: false
        z: 10
        color:  root.tooltipBg
        radius: 4
        border.color: root.tooltipBorder
        opacity: 0.95

        property string text: ""

        Text {
            id: ttText
            anchors { fill: parent; margins: 6 }
            color:          root.tooltipText
            font.pixelSize: root.fontSize
            font.family:    root.fontFamily
            text:           tooltip.text
        }

        width:  ttText.paintedWidth  + 12
        height: ttText.paintedHeight + 12
    }
}
