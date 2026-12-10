import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts

ApplicationWindow {
    id: root

    property string gameName: ""
    property var candidates: []
    property bool busy: false
    property int selectedIndex: -1
    property string errorText: ""

    signal coverChosen(string path)

    width: 760
    height: 640
    minimumWidth: 620
    minimumHeight: 500
    visible: false
    title: "Auto Cover"
    color: "#1b1b1b"
    modality: Qt.ApplicationModal
    flags: Qt.Dialog

    function openWith(name) {
        gameName = name
        candidates = []
        selectedIndex = -1
        errorText = ""
        busy = true
        statusLabel.text = "Searching for '" + gameName + "'..."

        if (transientParent) {
            x = Math.round(transientParent.x + (transientParent.width - width) / 2)
            y = Math.round(transientParent.y + (transientParent.height - height) / 2)
        }

        visible = true
        downloader.search(gameName)
    }

    function searchAgain() {
        candidates = []
        selectedIndex = -1
        errorText = ""
        busy = true
        downloader.search(gameName)
    }

    onClosing: downloader.cancel()

    CoverDownloader {
        id: downloader
    }

    Connections {
        target: downloader

        function onStatusChanged(status) {
            statusLabel.text = status
        }

        function onSearchFinished(list) {
            root.candidates = list
            root.busy = false
            root.errorText = ""
            statusLabel.text = "Pick a cover, or cancel."
        }

        function onSearchFailed(message) {
            root.busy = false
            root.errorText = message
        }

        function onCoverReady(path) {
            root.busy = false
            root.coverChosen(path)
            root.close()
        }

        function onCoverFailed(message) {
            root.busy = false
            root.errorText = message
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 22
        spacing: 12

        Label {
            text: "Auto Cover"
            color: "#ffffff"
            font.pixelSize: 20
            font.bold: true
        }

        Label {
            id: statusLabel
            text: ""
            color: "#b8b8b8"
            font.pixelSize: 13
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
        }

        BusyIndicator {
            running: root.busy
            visible: root.busy
            Layout.alignment: Qt.AlignHCenter
        }

        Label {
            visible: root.errorText !== ""
            text: root.errorText
            color: "#e74c3c"
            font.pixelSize: 13
            wrapMode: Text.WordWrap
            Layout.fillWidth: true
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.alignment: Qt.AlignHCenter
            spacing: 18

            Repeater {
                model: root.candidates

                delegate: Rectangle {
                    id: card
                    Layout.preferredWidth: 208
                    Layout.preferredHeight: 350
                    radius: 8
                    color: "#242424"
                    border.width: mouse.containsMouse || root.selectedIndex === index ? 2 : 1
                    border.color: root.selectedIndex === index
                                  ? "#3498db"
                                  : (mouse.containsMouse ? "#666666" : "#3a3a3a")
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 6

                        Image {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            source: modelData.imageUrl
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            cache: false
                            sourceSize.width: 400
                            sourceSize.height: 580
                        }

                        Label {
                            Layout.fillWidth: true
                            text: modelData.title
                            color: "#dddddd"
                            font.pixelSize: 12
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: mouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: !root.busy
                        onClicked: {
                            root.selectedIndex = index
                            root.errorText = ""
                            root.busy = true
                            downloader.download(index)
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            GHDButton {
                visible: !root.busy && root.candidates.length === 0
                         && root.errorText !== ""
                text: "Try Again"
                backgroundColor: "#3498db"
                backgroundColorHovered: "#2980b9"
                backgroundColorPressed: "#21618c"
                textColor: "#ffffff"
                onClicked: root.searchAgain()
            }

            Item { Layout.fillWidth: true }

            GHDButton {
                text: "Cancel"
                backgroundColor: "#2c2c2c"
                backgroundColorHovered: "#636363"
                backgroundColorPressed: "#2e2e2e"
                textColor: "#ffffff"
                onClicked: {
                    downloader.cancel()
                    root.close()
                }
            }
        }
    }
}
