// Concept A — Obsidian Micro-Capsule sync confirmation toast on the 480x480 OLED Dial.
// Mirrors Community's ToastCapsule: floats bottom-center cleanly inside the round
// 480x480 circular OLED bezel, shows a subtle emerald check badge +
// "<profile name>  Updated", and auto-dismisses after 2.6 s without intercepting
// touch or encoder gestures.
//
// Circle geometry check (center 240,240; radius 240):
//   y = 368..412 (height 44, radius 22, y_center = 390, dy = 150)
//   max width 316 => x_corner_center = 136 => sqrt(136^2 + 150^2) + 22 = 224.5 <= 240
//   Leaves >= 15 px inside the circular bezel at every corner and clears the
//   178 px center profile card (bottom y = 329) by 39 px.
import QtQuick

Item {
    id: root
    anchors.horizontalCenter: parent ? parent.horizontalCenter : undefined
    y: showing ? 368 : 426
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
        height: 44
        width: Math.min(row.implicitWidth + 28, 316)
        radius: height / 2
        color: "#FA111215"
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
                    font.pixelSize: 16
                    font.weight: Font.Bold
                }
            }

            Text {
                text: root.profileName
                color: "#FFFFFF"
                font.pixelSize: 16
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                maximumLineCount: 1
                width: Math.min(implicitWidth, 180)
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                text: "Updated"
                color: "#34D399"
                font.pixelSize: 16
                font.weight: Font.DemiBold
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
