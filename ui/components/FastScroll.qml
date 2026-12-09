// FastScroll.qml
//
// Wheel handler that scrolls a parent Flickable/ListView/GridView faster than
// the platform default. Declare it directly inside the scrolling view:
//
//   GridView {
//       id: view
//       FastScroll { flickable: view }
//   }
//
// The speed keeps the platform-style wheel step as the baseline and multiplies
// it, for both classic wheels (angleDelta) and high-resolution touchpads
// (pixelDelta). Adjust speedFactor to taste.

import QtQuick

WheelHandler {
    id: root

    // Multiplier applied on top of the platform's default wheel step.
    property real speedFactor: 1.5

    // Platform-style wheel lines per notch (Qt's default is 3; each line is 24 px).
    property int linesPerNotch: 3

    // The scrolling view to drive (a Flickable, ListView or GridView).
    // Pass it explicitly: inside a Flickable the handler's implicit `parent`
    // binding can stay null even though the handler receives the events.
    property Flickable flickable

    // We drive the Flickable ourselves instead of the handler's target property.
    target: null
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad

    onWheel: function(event) {
        var flick = flickable
        if (!flick) {
            event.accepted = false
            return
        }

        var dx = event.pixelDelta.x * speedFactor
        var dy = event.pixelDelta.y * speedFactor

        if (dx === 0 && dy === 0) {
            var step = linesPerNotch * 24 * speedFactor
            dx = event.angleDelta.x / 120 * step
            dy = event.angleDelta.y / 120 * step
        }

        if (dx === 0 && dy === 0) {
            event.accepted = false
            return
        }

        if (flick.moving)
            flick.cancelFlick()

        var minX = flick.originX !== undefined ? flick.originX : 0
        var minY = flick.originY !== undefined ? flick.originY : 0
        var maxX = minX + Math.max(0, flick.contentWidth - flick.width)
        var maxY = minY + Math.max(0, flick.contentHeight - flick.height)

        flick.contentX = Math.max(minX, Math.min(maxX, flick.contentX - dx))
        flick.contentY = Math.max(minY, Math.min(maxY, flick.contentY - dy))

        event.accepted = true
    }
}
