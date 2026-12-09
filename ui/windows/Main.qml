import QtQuick 2.15
import QtQuick.Controls.Universal
import QtQuick.Layouts 1.15
import QtQuick.Effects
import "../components"
import "../theme"

ApplicationWindow {
    id: window
    title: "GHD Launcher l"
    visible: true
    width: 1120
    height: 700
    minimumWidth: 620 + 16
    Universal.theme: Universal.Dark
    color: Theme.backgroundColor

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        SearchBar {
            id: searchBarId
        }

        // Wrapper around GridView/ListView Loader
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: 1
            color: "transparent"

            // Empty state message shown when there are no games
            Text {
                anchors.centerIn: parent
                text: "Press the + Button to Add a Game"
                color: "gray"
                font.pixelSize: 14
                visible: (gameManager?.displayGames?.length ?? 1) < 1
            }

            // Switch between GridView and ListView
            Loader {
                id: viewLoader
                sourceComponent: heatmapViewComponent // TEMP-VERIFY: was gridViewComponent
                anchors.fill: parent
                anchors.horizontalCenter: parent.horizontalCenter
            }

            // 1. Grid View Component
            Component {
                id: gridViewComponent

                // This wrapper around the gridview is key!
                // the loader automatically overwrites its components width/height to its own size!
                // so with a wrapper, the wrapper gets the loaders size not the gridview
                // otherwise we could not center the gridview (set its width)
                Rectangle {
                    color: "transparent"

                    // Card Grid
                    GridView {
                        id: gridId
                        boundsBehavior: Flickable.StopAtBounds
                        cellWidth: Theme.gridViewCardWidth
                        cellHeight: Theme.gridViewCardHeight
                        clip: true
                        anchors.horizontalCenter: parent.horizontalCenter
                        model: gameManager?.displayGames

                        // Centering logic
                        property int columns: Math.max(1, Math.floor(parent.width / cellWidth))
                        width: columns * cellWidth
                        height: parent.height

                        // Grid Cell
                        delegate: GridViewCard {}
                    }
                }
            }

            // 2. List View Component
            Component {
                id: listViewComponent

                // Card List
                ListView {
                    boundsBehavior: Flickable.StopAtBounds
                    model: gameManager?.displayGames
                    clip: true

                    // List View Delegate
                    delegate: ListViewCard {}
                }
            }

            // 3. Heatmap View Component
            Component {
                id: heatmapViewComponent

                Item {
                    property var heatmapYears: []
                    property var heatmapData: gameManager?.getYearlyPlaytimeHeatmap(new Date().getFullYear())
                    property var hourlyData: gameManager?.getHourlyPlayDistribution(new Date().getFullYear())

                    Component.onCompleted: {
                        heatmapYears = gameManager?.getHeatmapYears() ?? []
                    }

                    // Refresh when games or sessions change
                    Connections {
                        target: gameManager
                        function onGamesChanged() {
                            heatmapYears = gameManager.getHeatmapYears()
                            heatmapData = gameManager.getYearlyPlaytimeHeatmap(heatmap.year)
                            hourlyData = gameManager.getHourlyPlayDistribution(heatmap.year)
                        }
                    }

                    GHHeatmap {
                        id: heatmap
                        anchors.top: parent.top
                        anchors.topMargin: 16
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 220
                        model: heatmapData
                        years: heatmapYears
                        onYearChanged: {
                            heatmapData = gameManager.getYearlyPlaytimeHeatmap(year)
                            hourlyData = gameManager.getHourlyPlayDistribution(year)
                        }
                    }

                    GHDaytimeGraph {
                        id: daytimeGraph
                        x: heatmap.gridOriginX
                        width: heatmap.gridWidth
                        anchors.top: heatmap.bottom
                        anchors.topMargin: 8
                        height: heatmap.height
                        marginLeft: 0
                        marginRight: 0
                        model: hourlyData
                        year: heatmap.year
                    }
                }
            }

            // This item preloads the ListViewComponent for faster first time switch
            // Note: Slower Load time and more memory usage but snappier first time switch to ListView
            // Item {
            //     id: listViewComponentPreload
            //     visible: false
            //     property Item preloadedListViewComponent: listViewComponent.createObject(listViewComponentPreload)
            // }
        }
    }
}
