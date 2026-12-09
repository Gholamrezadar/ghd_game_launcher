import QtQuick
import QtQuick.Layouts 1.15
import QtQuick.Effects
import "../utils"
// import "../theme"

Rectangle {

    id: gridCard

    property bool isHovered: mouseArea.containsMouse || editButton.hovered || sessionsButton.hovered
    width: gridId.cellWidth
    height: gridId.cellHeight
    color: "transparent"

    // Lazily verify the executable once the card is shown, then fade the
    // thumbnail to grayscale if the game is no longer installed.
    property bool installed: true
    property string gameName: modelData ? modelData.name : ""

    function checkInstalled() {
        installed = gameManager ? gameManager.isGameInstalled(modelData.name) : true
    }

    Component.onCompleted: checkTimer.restart()
    onGameNameChanged: {
        installed = true
        checkTimer.restart()
    }

    Timer {
        id: checkTimer
        interval: 120
        repeat: false
        onTriggered: gridCard.checkInstalled()
    }


    // Visible Card
    Rectangle {
        id: card
        color: Theme.gridViewCardColor
        radius: Theme.gridViewCardRadius
        anchors.margins: Theme.gridViewCardMargin
        anchors.fill: parent
        state: "default"

        // Full screen poster/image (always visible)
        RoundedImage {
            id: posterImage
            anchors.fill: parent
            source: modelData.posterUrl.startsWith("file:///")
            ? modelData.posterUrl
            : "file:///" + modelData.posterUrl

            fillMode: Image.PreserveAspectCrop
            visible: modelData.posterUrl !== ""
            radius: Theme.gridViewCardRadius
            saturation: gridCard.installed ? 0.0 : -1.0
        }

        // Top-right action buttons
        Row {
            id: actionButtons
            z: 10000
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 4
            anchors.rightMargin: 4
            spacing: 2

            GHDToolButton {
                id: sessionsButton
                toolTipText: "View sessions"
                iconSource: "qrc:/icons/icon_calendar_2.svg"
                opacity: isHovered ? 1 : 0
                iconColor: Theme.toolButtonIconColor
                iconColorPressed: Theme.toolButtonPressedColor
                iconColorHovered: Theme.toolButtonHoveredColor

                onHoveredChanged: {
                    if (hovered) {
                        card.state = "hovered"
                    } else if (!mouseArea.containsMouse && !editButton.hovered) {
                        card.state = "default"
                    }
                }

                onClicked: {
                    gameManager.setCurrentGame(modelData.name)
                    var component = Qt.createComponent("../windows/SessionsListWindow.qml")
                    if (component.status === Component.Ready) {
                        var win = component.createObject(null, { visible: true })
                        win.show()
                    }
                }
            }

            GHDToolButton {
                id: editButton
                toolTipText: "Edit information"
                iconSource: "qrc:/icons/icon_edit_2.svg"
                opacity: isHovered ? 1 : 0
                iconColor: Theme.toolButtonIconColor
                iconColorPressed: Theme.toolButtonPressedColor
                iconColorHovered: Theme.toolButtonHoveredColor

                onHoveredChanged: {
                    if (hovered) {
                        card.state = "hovered"
                    } else if (!mouseArea.containsMouse && !sessionsButton.hovered) {
                        card.state = "default"
                    }
                }

                onClicked: {
                    print("Editing", modelData.name)
                    var component = Qt.createComponent("../windows/EditGameWindow.qml")
                    if (component.status === Component.Ready) {
                        var win = component.createObject(null, {
                            visible: true,
                            game: {
                                name:             modelData.name,
                                exePath:          modelData.executablePath,
                                posterUrl:        modelData.posterUrl,
                                totalPlaytimeSec: modelData.totalPlaytimeSec
                            }
                        })
                        win.show()
                    }
                }
            }
        }

        // Fallback background when no poster
        Rectangle {
            anchors.fill: parent
            color: "#222"
            visible: modelData.posterUrl === ""

            Text {
                anchors.centerIn: parent
                text: modelData.name.charAt(0).toUpperCase()
                font.pixelSize: 64
                font.bold: true
                color: "#444"
            }
        }

        // Dark overlay (fades in on hover)
        Rectangle {
            id: overlay
            anchors.fill: parent
            // color: Theme.gridViewCardHoverBackgroundColor
            // color: "transparent"
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: "transparent"
                }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(0, 0, 0, 0.9)
                }
            }
            opacity: 0.0
            radius: Theme.gridViewCardRadius
        }

        // Game information at bottom (fades in on hover)
        Column {
            id: gameInfo
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 12
            spacing: 4
            opacity: 0.0

            // Game name (larger font)
            Text {
                width: parent.width
                text: modelData.name
                font.pixelSize: Theme.gridViewCardTitleSize
                font.bold: true
                color: Theme.gridViewCardTitleColor
                elide: Text.ElideRight
                maximumLineCount: 2
                wrapMode: Text.Wrap
            }

            // Playtime and date added (smaller font)
            Text {
                width: parent.width
                // text: modelData.playtimeMin + " Minutes  |  Played " + Qt.formatDate(
                //           modelData.lastPlayed, "M/d/yyyy")
                text: Utils.formatPlaytime(modelData.totalPlaytimeSec) + " | " + Utils.formatLastPlayed(modelData.lastPlayed)
                font.pixelSize: Theme.gridViewCardSubtitleSize
                color: Theme.gridViewCardSubtitleColor
                elide: Text.ElideRight
            }
        }

        // Mouse interaction
        MouseArea {
            id: mouseArea
            anchors.fill: parent
            hoverEnabled: true

            onEntered: card.state = "hovered"
            onExited: {
                // Only exit hover state if neither action button is hovered
                if (!editButton.hovered && !sessionsButton.hovered) {
                    card.state = "default"
                }
            }
            onPressed: card.state = "pressed"
            onReleased: card.state = containsMouse ? "hovered" : "default"
            cursorShape: "PointingHandCursor"

            onClicked: {
                // Handle card click - launch game, show details, etc.
                console.log("Clicked:", modelData.name)
                gameManager.launchGame(modelData.name)
            }
        }

        // States
        states: [
            State {
                name: "default"
                PropertyChanges {
                    target: overlay
                    opacity: 0.8
                }
                PropertyChanges {
                    target: gameInfo
                    opacity: 1.0
                }
                PropertyChanges {
                    target: editButton
                    opacity: 0.0
                }
                PropertyChanges {
                    target: sessionsButton
                    opacity: 0.0
                }
            },
            State {
                name: "hovered"
                PropertyChanges {
                    target: overlay
                    opacity: 1.0
                }
                PropertyChanges {
                    target: gameInfo
                    opacity: 1.0
                }
                PropertyChanges {
                    target: editButton
                    opacity: 1.0
                }
                PropertyChanges {
                    target: sessionsButton
                    opacity: 1.0
                }
            },
            State {
                name: "pressed"
                PropertyChanges {
                    target: overlay
                    opacity: 0.8
                }
                PropertyChanges {
                    target: gameInfo
                    opacity: 1.0
                }
                PropertyChanges {
                    target: card
                    scale: 0.98
                }
            }
        ]

        // Transitions
        transitions: [
            Transition {
                from: "*"
                to: "*"
                NumberAnimation {
                    properties: "opacity,scale"
                    duration: 200
                    easing.type: Easing.OutQuad
                }
            }
        ]
    }
}
