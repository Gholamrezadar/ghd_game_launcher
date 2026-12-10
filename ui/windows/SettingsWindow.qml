import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "../components"
import "../theme"

ApplicationWindow {
    id: window
    width: 440
    height: 340
    minimumWidth: 360
    minimumHeight: 260
    visible: true
    title: "Settings"
    color: Theme.backgroundColor

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 24
        spacing: 14

        Label {
            text: "Backup"
            color: "#8a8a8a"
            font.pixelSize: 13
        }

        RowLayout {
            spacing: 12

            GHDButton {
                text: "Export"
                radius: 6
                Layout.preferredWidth: 100
                Layout.preferredHeight: 40
                backgroundColor: "#2c2c2c"
                backgroundColorHovered: "#636363"
                backgroundColorPressed: "#2e2e2e"
                textColor: "#ffffff"
                onClicked: {
                    exportDialog.currentFile = gameManager.suggestedExportFilePath()
                    exportDialog.open()
                }
            }

            GHDButton {
                text: "Import"
                radius: 6
                Layout.preferredWidth: 100
                Layout.preferredHeight: 40
                backgroundColor: "#2c2c2c"
                backgroundColorHovered: "#636363"
                backgroundColorPressed: "#2e2e2e"
                textColor: "#ffffff"
                onClicked: importDialog.open()
            }

            Item { Layout.fillWidth: true }
        }

        Label {
            id: statusLabel
            visible: opacity > 0
            opacity: 0
            color: statusOk ? "#2ecc71" : "#e74c3c"
            font.pixelSize: 12
            wrapMode: Text.WordWrap
            Layout.fillWidth: true

            property bool statusOk: true

            Behavior on opacity { NumberAnimation { duration: 180 } }

            Timer {
                id: statusTimer
                interval: 2500
                onTriggered: statusLabel.opacity = 0
            }

            function show(message, ok) {
                statusOk = ok
                text = message
                opacity = 1
                statusTimer.restart()
            }
        }

        Item { Layout.fillHeight: true }
    }

    FileDialog {
        id: exportDialog
        title: "Export Library"
        fileMode: FileDialog.SaveFile
        nameFilters: ["JSON files (*.json)"]
        defaultSuffix: "json"
        onAccepted: {
            var err = gameManager.exportData(selectedFile)
            statusLabel.show(err === "" ? "Exported" : err, err === "")
        }
    }

    FileDialog {
        id: importDialog
        title: "Import Library"
        fileMode: FileDialog.OpenFile
        nameFilters: ["JSON files (*.json)"]
        onAccepted: {
            var err = gameManager.importData(selectedFile)
            statusLabel.show(err === "" ? "Imported" : err, err === "")
        }
    }
}
