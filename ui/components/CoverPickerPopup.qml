import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts

ApplicationWindow {
    id: root

    property string gameName: ""
    property var candidates: []
    property bool loading: false
    property bool downloading: false
    property int loadedImages: 0
    property int failedImages: 0
    property string errorText: ""

    readonly property bool imagesReady: candidates.length > 0
                                         && (loadedImages + failedImages) >= candidates.length
    readonly property int gridColumns: candidates.length === 4 ? 2
                                                                : Math.max(1, candidates.length)
    readonly property bool twoRows: candidates.length === 4

    signal coverChosen(string path)

    width: 680
    height: twoRows ? 760 : 620
    minimumWidth: 520
    minimumHeight: 480
    visible: false
    title: "Auto Cover"
    color: "#1b1b1b"
    modality: Qt.ApplicationModal
    flags: Qt.Dialog

    function openWith(name) {
        gameName = name
        candidates = []
        loadedImages = 0
        failedImages = 0
        errorText = ""
        loading = true
        downloading = false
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
        loadedImages = 0
        failedImages = 0
        errorText = ""
        loading = true
        downloading = false
        statusLabel.text = "Searching for '" + gameName + "'..."
        downloader.search(gameName)
    }

    function forceImagesReady() {
        if (!imagesReady && candidates.length > 0)
            failedImages = candidates.length
    }

    onImagesReadyChanged: {
        if (imagesReady) {
            previewTimeout.stop()
            loading = false
            statusLabel.text = ""
        }
    }

    onClosing: downloader.cancel()

    Timer {
        id: previewTimeout
        interval: 20000
        repeat: false
        onTriggered: root.forceImagesReady()
    }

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
            root.loadedImages = 0
            root.failedImages = 0
            root.errorText = ""
            root.loading = true
            statusLabel.text = "Loading cover previews..."
            previewTimeout.restart()
        }

        function onSearchFailed(message) {
            root.loading = false
            root.errorText = message
        }

        function onCoverReady(path) {
            root.downloading = false
            root.coverChosen(path)
            root.close()
        }

        function onCoverFailed(message) {
            root.downloading = false
            root.errorText = message
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 22
        spacing: 12

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            GridLayout {
                id: candidateGrid
                anchors.centerIn: parent
                columns: root.gridColumns
                rowSpacing: 14
                columnSpacing: 14
                visible: root.candidates.length > 0
                opacity: root.imagesReady ? 1.0 : 0.0
                Behavior on opacity { NumberAnimation { duration: 200 } }

                Repeater {
                    model: root.candidates

                    delegate: Rectangle {
                        id: card
                        Layout.preferredWidth: Theme.gridViewCardWidth
                        Layout.preferredHeight: Theme.gridViewCardHeight
                        radius: Theme.gridViewCardRadius
                        color: Theme.gridViewCardColor
                        clip: true

                        property bool counted: false

                        RoundedImage {
                            id: posterImage
                            anchors.fill: parent
                            source: modelData.imageUrl
                            fillMode: Image.PreserveAspectCrop
                            radius: Theme.gridViewCardRadius
                            asynchronous: true
                            sourceSize.width: 400
                            sourceSize.height: 600
                            onStatusChanged: card.countStatus(posterImage.status)
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.gridViewCardRadius
                            color: "#222222"
                            visible: posterImage.status === Image.Error

                            Text {
                                anchors.centerIn: parent
                                text: "No preview"
                                color: "#666666"
                                font.pixelSize: 14
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.gridViewCardRadius
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "transparent" }
                                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.9) }
                            }
                            opacity: mouse.containsMouse ? 1.0 : 0.8
                            Behavior on opacity { NumberAnimation { duration: 150 } }
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 12
                            text: modelData.title
                            font.pixelSize: Theme.gridViewCardTitleSize
                            font.bold: true
                            color: Theme.gridViewCardTitleColor
                            elide: Text.ElideRight
                            maximumLineCount: 2
                            wrapMode: Text.Wrap
                        }

                        MouseArea {
                            id: mouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: !root.loading && !root.downloading
                            onClicked: {
                                root.errorText = ""
                                root.downloading = true
                                downloader.download(index)
                            }
                        }

                        Component.onCompleted: countStatus(posterImage.status)

                        function countStatus(status) {
                            if (counted)
                                return
                            if (status === Image.Ready || status === Image.Error) {
                                counted = true
                                if (status === Image.Ready)
                                    root.loadedImages += 1
                                else
                                    root.failedImages += 1
                            }
                        }
                    }
                }
            }

            BusyIndicator {
                z: 10
                anchors.centerIn: parent
                running: root.loading
                visible: root.loading
            }

            Label {
                id: statusLabel
                z: 10
                anchors.top: parent.verticalCenter
                anchors.topMargin: 46
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(parent.width, 560)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                color: "#b8b8b8"
                font.pixelSize: 13
                visible: root.loading
            }

            Label {
                z: 10
                anchors.centerIn: parent
                width: Math.min(parent.width, 560)
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: root.errorText
                color: "#e74c3c"
                font.pixelSize: 14
                visible: !root.loading && !root.imagesReady && root.errorText !== ""
            }
        }

        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: root.errorText
            color: "#e74c3c"
            font.pixelSize: 13
            visible: root.imagesReady && root.errorText !== ""
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            GHDButton {
                visible: !root.loading && !root.downloading
                         && root.candidates.length === 0 && root.errorText !== ""
                text: "Try Again"
                backgroundColor: "#3498db"
                backgroundColorHovered: "#2980b9"
                backgroundColorPressed: "#21618c"
                textColor: "#ffffff"
                onClicked: root.searchAgain()
            }

            Item { Layout.fillWidth: true }

            BusyIndicator {
                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                running: root.downloading
                visible: root.downloading
            }

            Label {
                text: "Downloading cover..."
                color: "#b8b8b8"
                font.pixelSize: 13
                visible: root.downloading
            }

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
