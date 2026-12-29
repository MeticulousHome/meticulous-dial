// The bug report's option pills (BugReport.tsx's optionList: .settings-fixed-item-container.bug-report-options
// with .settings-fixed-item.settings-item, quick-settings.css, settings.css, bugReport.css): stacked at the
// bottom of the 420 px bubble, each 30 px tall every 33 px, 81 % wide plus 14 px / 9 % padding (392 px), flush
// right. ABC Diatype Mono 18 px, 1 px letter-spacing, upper case, #dddddd; the active one black on the yellow
// half of a 200 % gradient. A `hold` option carries a HOLD badge; held, its yellow slides away to the right
// while the text turns white (bug-report-hold-fill, 1 s ease), then holdFinished().
//
// options: [{ key, label, useableWidthPercentage, hold }]
import QtQuick
import Dial

Item {
    id: list
    property var options: []
    property int activeIndex: 0
    property string holdAnimation: "stopped"
    property real marginBottom: 50
    signal holdFinished()

    // Centered circular-safe options bar (replaces clipped right-aligned bubble list).
    readonly property real boxWidth: 480
    readonly property real itemHeight: 36
    readonly property real step: 42
    readonly property string dialFocusedLabel: options.length && options[activeIndex] ? options[activeIndex].label : ""

    width: boxWidth
    height: options.length * step
    y: (parent ? parent.height : 480) - marginBottom - height
    visible: options.length > 0

    // The hold fill: background-position 100 % -> 0 % and color #0f0f0f -> #ffffff, 1 s ease, forwards.
    property real holdProgress: 0
    NumberAnimation {
        id: hold
        target: list
        property: "holdProgress"
        from: 0
        to: 1
        duration: 1000
        easing.type: Easing.Bezier
        easing.bezierCurve: Motion.EASE
        onFinished: list.holdFinished()
    }
    readonly property bool holding: holdAnimation === "running" && !!options[activeIndex] && !!options[activeIndex].hold
    onHoldingChanged: {
        if (holding) hold.restart()
        else { hold.stop(); holdProgress = 0 }
    }

    Repeater {
        model: list.options.length
        Item {
            id: row
            required property int index
            readonly property var option: list.options[index] || ({})
            readonly property bool active: index === list.activeIndex
            readonly property bool holdingThis: active && list.holding
            readonly property real rowY: list.y + index * list.step
            readonly property real dy: Math.max(Math.abs(rowY - 240), Math.abs(rowY + list.itemHeight - 240))
            readonly property real maxSafeW: dy >= 216 ? 180 : Math.floor(2 * Math.sqrt(216 * 216 - dy * dy))
            readonly property color textColor: !active ? Theme.gray7
                                               : holdingThis ? Qt.tint(Theme.black, Qt.rgba(1, 1, 1, list.holdProgress)) : Theme.black
            width: Math.min(280, maxSafeW)
            height: list.itemHeight
            anchors.horizontalCenter: parent.horizontalCenter
            y: index * list.step
            clip: true

            Rectangle {
                visible: row.active
                x: row.holdingThis ? list.holdProgress * row.width : 0
                width: row.width
                height: row.height
                radius: 4
                color: Theme.brandYellow
            }
            CssText {
                id: label
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.right: badge.visible ? badge.left : parent.right
                anchors.rightMargin: badge.visible ? 8 : 12
                horizontalAlignment: badge.visible ? Text.AlignLeft : Text.AlignHCenter
                text: row.option.label || ""
                elide: Text.ElideRight
                clip: true
                color: row.textColor
                font.family: Theme.fontMono
                font.pixelSize: 18
                font.letterSpacing: 1.6
                font.capitalization: row.option.key === "editContactEmail" ? Font.MixedCase : Font.AllUppercase
            }
            Rectangle {
                id: badge
                visible: !!row.option.hold
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                width: badgeText.implicitWidth + 10
                height: 20
                radius: 4
                color: "transparent"
                border.width: 1
                border.color: row.textColor
                CssText {
                    id: badgeText
                    anchors.centerIn: parent
                    text: "HOLD"
                    color: row.textColor
                    font.family: Theme.fontMono
                    font.pixelSize: 12
                    font.letterSpacing: 0.6
                    cssLineHeight: 12
                }
            }
        }
    }
}
