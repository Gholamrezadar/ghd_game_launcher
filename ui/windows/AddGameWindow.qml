import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "../components"

ApplicationWindow {
    id: window
    width: 600
    height: 300
    minimumWidth: 480
    minimumHeight: 240
    visible: true
    title: "Add New Game"

    Component.onCompleted: nameInput.forceActiveFocus()

    Rectangle {
        anchors.fill: parent
        color: Theme.backgroundColor

        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width * 0.88
            spacing: 14

            // ── Name ──────────────────────────────────────────────────────────────
            RowLayout {
                spacing: 10
                Label {
                    text: "Name:"
                    color: "#cccccc"
                    Layout.preferredWidth: 90
                    horizontalAlignment: Text.AlignRight
                    Layout.alignment: Qt.AlignVCenter
                }
                GHDTextField {
                    id: nameInput
                    Layout.fillWidth: true
                    placeholderText: "Enter a name"
                    backgroundColor:        "#2c2c2c"
                    backgroundColorFocused: "#333333"
                    textColor:              "#ffffff"
                    placeholderColor:       "#888888"
                    borderColor:            "#444444"
                    borderColorFocused:     "#3498db"
                    radius: 6
                }
            }

            // ── Executable ────────────────────────────────────────────────────────
            RowLayout {
                spacing: 10
                Label {
                    text: "Executable:"
                    color: "#cccccc"
                    Layout.preferredWidth: 90
                    horizontalAlignment: Text.AlignRight
                    Layout.alignment: Qt.AlignVCenter
                }
                GHDTextField {
                    id: exeInput
                    Layout.fillWidth: true
                    placeholderText: "Select an Executable…"
                    readOnly: true
                    backgroundColor:        "#2c2c2c"
                    backgroundColorFocused: "#333333"
                    textColor:              "#ffffff"
                    placeholderColor:       "#888888"
                    borderColor:            "#444444"
                    borderColorFocused:     "#3498db"
                    radius: 6
                }
                GHDButton {
                    text: "Browse"
                    Layout.preferredWidth: 80
                    backgroundColor:        '#2c2c2c'
                    backgroundColorHovered: '#636363'
                    backgroundColorPressed: '#2e2e2e'
                    textColor: "#ffffff"
                    onClicked: exeDialog.open()
                }
            }

            // ── Cover / Poster ────────────────────────────────────────────────────
            RowLayout {
                spacing: 10
                Label {
                    text: "Cover:"
                    color: "#cccccc"
                    Layout.preferredWidth: 90
                    horizontalAlignment: Text.AlignRight
                    Layout.alignment: Qt.AlignVCenter
                }
                GHDTextField {
                    id: coverInput
                    Layout.fillWidth: true
                    placeholderText: "Select a Cover Image..."
                    readOnly: true
                    backgroundColor:        "#2c2c2c"
                    backgroundColorFocused: "#333333"
                    textColor:              "#ffffff"
                    placeholderColor:       "#888888"
                    borderColor:            "#444444"
                    borderColorFocused:     "#3498db"
                    radius: 6
                }
                GHDButton {
                    text: "Browse"
                    Layout.preferredWidth: 80
                    backgroundColor:        '#2c2c2c'
                    backgroundColorHovered: '#636363'
                    backgroundColorPressed: '#2e2e2e'
                    textColor: "#ffffff"
                    onClicked: coverDialog.open()
                }
                GHDButton {
                    text: "Auto"
                    Layout.preferredWidth: 64
                    backgroundColor:        '#2c2c2c'
                    backgroundColorHovered: '#636363'
                    backgroundColorPressed: '#2e2e2e'
                    textColor: "#ffffff"
                    onClicked: {
                        const name = nameInput.text.trim()
                        if (name === "") {
                            errorLabel.text = "Enter a name first so we can search for a cover."
                            return
                        }
                        errorLabel.text = ""
                        coverPicker.openWith(name)
                    }
                }
            }

            // ── Error label ───────────────────────────────────────────────────────
            Label {
                id: errorLabel
                visible: text !== ""
                color: "#e74c3c"
                font.pixelSize: 12
                Layout.alignment: Qt.AlignHCenter
            }

            // ── Submit ────────────────────────────────────────────────────────────
            GHDButton {
                text: "Add Game"
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 120
                Layout.topMargin: 4
                backgroundColor:        "#3498db"
                backgroundColorHovered: "#2980b9"
                backgroundColorPressed: "#21618c"
                textColor: "#ffffff"
                onClicked: {
                    // Basic validation
                    if (nameInput.text.trim() === "") {
                        errorLabel.text = "Name cannot be empty."
                        return
                    }
                    if (exeInput.text.trim() === "") {
                        errorLabel.text = "Please select an executable."
                        return
                    }
                    errorLabel.text = ""

                    gameManager.addGame(
                        nameInput.text.trim(),
                        exeInput.text.trim(),
                        coverInput.text.trim()
                    )

                    window.close()
                    gameManager.gamesChanged()
                }
            }
        }

        FileDialog {
            id: exeDialog
            title: "Select an Executable"
            onAccepted: exeInput.text = exeDialog.selectedFile
        }

        FileDialog {
            id: coverDialog
            title: "Select a Cover Image"
            onAccepted: coverInput.text = coverDialog.selectedFile
        }

        CoverPickerPopup {
            id: coverPicker
            transientParent: window
            onCoverChosen: function(path) {
                coverInput.text = path
                errorLabel.text = ""
            }
        }
    }
}