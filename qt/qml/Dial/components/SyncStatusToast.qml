// Concept A — Obsidian Micro-Capsule sync confirmation toast on the 480x480 OLED Dial.
// Mirrors Community's MachineSyncToast.tsx: floats top-center, shows a subtle emerald
// check badge + "<profile name>  Updated", and auto-dismisses after 2.6 s without
// intercepting touch or encoder gestures.
import QtQuick

Item {
    id: root
    anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
    y: showing ? 24 : 10
    z: 90
    width: pill.width
    height: pill.height
    opacity: showing ? 1 : 0
    visible: opacity > 0.01

    property bool showing: false
    property string profileName: ""

    function showUpdated(name) {
        profileName = (name && name.length > 0) ? name : "Profile"
        showing = true
        hideTimer.restart()
    }

    Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

    Timer {
        id: hideTimer
        interval: 2600
        repeat: false
        onTriggered: root.showing = false
    }

    Rectangle {
        id: pill
        height: 40
        width: Math.min(row.implicitWidth + 28, 340)
        radius: height / 2
        color: "#F0111215"
        border.width: 1
        border.color: "#6634D399"

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8

            Rectangle {
                width: 22
                height: 22
                radius: 11
                color: "#3334D399"
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    anchors.centerIn: parent
                    text: "✓"
                    color: "#34D399"
                    font.pixelSize: 18
                    font.weight: Font.Bold
                }
            }

            Text {
                text: root.profileName
                color: "#FFFFFF"
                font.pixelSize: 18
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                maximumLineCount: 1
                width: Math.min(implicitWidth, 180)
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                text: "Updated"
                color: "#34D399"
                font.pixelSize: 18
                font.weight: Font.DemiBold
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
