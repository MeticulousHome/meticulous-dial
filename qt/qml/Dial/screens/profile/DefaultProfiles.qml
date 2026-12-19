// Curated + Simple profile picker reached from the "+" (New Profile) card on ProfileHome.
// Lists every profile returned by GET /api/v1/profile/defaults (curated recommended profiles
// plus Simple, followed by Back) in a centred vertical list inside the 480x480 round display.
// Turning right moves down, turning left moves up; pushing opens the chosen template in
// PressetSettings (or returns home on Back).
import QtQuick
import Dial
import "../home" as Home
import "../../Core/DefaultProfilesLogic.js" as DefaultProfilesLogic

Item {
    id: screen
    anchors.fill: parent
    property bool transitioning: false

    readonly property bool loading: Profiles.defaultProfiles === null
    readonly property var entries: loading ? [] : DefaultProfilesLogic.pickerEntries(Profiles.defaultProfiles)
    readonly property int profileCount: Math.max(entries.length - 1, 0)
    property int activeIndex: 0

    readonly property var activeEntry: entries.length > 0
        ? entries[Math.min(Math.max(activeIndex, 0), entries.length - 1)] : null
    readonly property string dialFocusedLabel: activeEntry ? activeEntry.name : ""
    readonly property int dialProbe_defaultProfileCount: profileCount
    readonly property int dialProbe_activeIndex: activeIndex

    readonly property int rowWidth: 364
    readonly property int rowHeight: 76
    readonly property int rowGap: 10
    readonly property int rowPitch: rowHeight + rowGap

    onEntriesChanged: {
        if (entries.length === 0) activeIndex = 0
        else if (activeIndex >= entries.length) activeIndex = entries.length - 1
    }

    Component.onCompleted: Profiles.refetchDefaults()

    DimScreen {}

    Rectangle {
        anchors.fill: parent
        color: Theme.black
    }

    GestureHandler {
        enabled: !Nav.bubbleInterceptsGesture
        onTurnLeft: {
            if (screen.transitioning || screen.entries.length === 0) return
            screen.activeIndex = Math.max(screen.activeIndex - 1, 0)
        }
        onTurnRight: {
            if (screen.transitioning || screen.entries.length === 0) return
            screen.activeIndex = Math.min(screen.activeIndex + 1, screen.entries.length - 1)
        }
        onPressDown: {
            const entry = screen.activeEntry
            if (!entry || entry.kind === "back") {
                Nav.setScreen("profileHome")
                Nav.closeBubble()
                return
            }
            Profiles.settingsIndex = 0
            Profiles.isCreatingProfile = true
            Profiles.settingsProfile = Profiles.addSettingsToProfile(Profiles.newProfileFromTemplate(entry.profile))
            Nav.setScreen("pressetSettings")
            Nav.closeBubble()
        }
    }

    LoadingScreen {
        visible: screen.loading
    }

    // ---- vertical profile list (symmetric around y=240 between top NavTitle pill and bottom counter)
    Item {
        id: listContainer
        x: 0
        y: 104
        width: parent.width
        height: 272
        visible: !screen.loading
        clip: true

        Item {
            id: viewport
            x: (listContainer.width - width) / 2
            width: screen.rowWidth
            height: listContainer.height
            y: -screen.activeIndex * screen.rowPitch + (240 - listContainer.y) - screen.rowHeight / 2
            Behavior on y { NumberAnimation { duration: 150; easing.type: Easing.Bezier; easing.bezierCurve: Motion.EASE } }

            Repeater {
                id: rows
                model: screen.entries.length
                delegate: Item {
                    id: row
                    required property int index
                    readonly property var entry: screen.entries[index] || ({ kind: "back", name: "Back", summary: "", image: "", accentColor: "#e0dcd0" })
                    readonly property bool isActive: index === screen.activeIndex
                    readonly property bool isBack: entry.kind === "back"
                    readonly property bool hasImage: !isBack && entry.image.length > 0

                    y: index * screen.rowPitch
                    width: viewport.width
                    height: screen.rowHeight
                    visible: viewport.y + y + height > 0 && viewport.y + y < listContainer.height
                    opacity: isActive ? 1.0 : 0.45
                    Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.Bezier; easing.bezierCurve: Motion.EASE } }

                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        color: row.isActive ? "#181715" : "transparent"
                        border.color: row.isActive ? (row.isBack ? Theme.brandYellow : row.entry.accentColor) : "transparent"
                        border.width: row.isActive ? 1.5 : 0
                    }

                    // Profile artwork thumbnail (52x52 framed in accentColor)
                    Rectangle {
                        id: thumbFrame
                        visible: !row.isBack
                        readonly property bool imageReady: row.hasImage && thumbImage.status !== Image.Error
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 52
                        height: 52
                        radius: 4
                        color: imageReady ? row.entry.accentColor : Theme.gray2
                        border.color: imageReady ? "transparent" : row.entry.accentColor
                        border.width: imageReady ? 0 : 1.5

                        Home.RetryingImage {
                            id: thumbImage
                            visible: thumbFrame.imageReady
                            anchors.centerIn: parent
                            width: 46
                            height: 46
                            sourceSize: Qt.size(64, 64)
                            asynchronous: true
                            fillMode: Image.PreserveAspectCrop
                            picture: row.hasImage ? Api.profileImageUrl(row.entry.image) : ""
                        }

                        Image {
                            visible: !thumbFrame.imageReady
                            anchors.centerIn: parent
                            width: 26
                            height: 26
                            sourceSize: Qt.size(26, 26)
                            source: Theme.asset("icons/plus.svg")
                            opacity: 0.85
                        }
                    }

                    // Profile title + compact recipe summary
                    Column {
                        visible: !row.isBack
                        x: 76
                        width: parent.width - 88
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3

                        Text {
                            width: parent.width
                            text: row.entry.name
                            textFormat: Text.PlainText
                            color: row.isActive ? Theme.white : Theme.cream
                            font.family: Theme.fontRegular
                            font.pixelSize: row.isActive ? 21 : 19
                            font.letterSpacing: -0.3
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: row.entry.summary.length > 0
                            width: parent.width
                            text: row.entry.summary
                            textFormat: Text.PlainText
                            color: row.isActive ? Theme.gray9 : Theme.gray6
                            font.family: Theme.fontRegular
                            font.pixelSize: 13
                            lineHeight: 1.15
                            wrapMode: row.isActive ? Text.WordWrap : Text.NoWrap
                            maximumLineCount: row.isActive ? 2 : 1
                            elide: Text.ElideRight
                        }
                    }

                    // Back row
                    Text {
                        visible: row.isBack
                        anchors.centerIn: parent
                        text: "BACK"
                        textFormat: Text.PlainText
                        color: row.isActive ? Theme.brandYellow : Theme.gray7
                        font.family: Theme.fontMono
                        font.pixelSize: 20
                        font.letterSpacing: 2.2
                    }
                }
            }
        }

        // Top & bottom fade inside the clipped list band
        Rectangle {
            anchors.fill: parent
            color: "transparent"
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#ff000000" }
                GradientStop { position: 0.14; color: "#00000000" }
                GradientStop { position: 0.86; color: "#00000000" }
                GradientStop { position: 1.0; color: "#ff000000" }
            }
        }
    }

    // Subtle position indicator ("1 / 6") at bottom of the circle, outside the clipped list
    Text {
        visible: !screen.loading && screen.profileCount > 0 && screen.activeEntry && screen.activeEntry.kind === "profile"
        anchors.horizontalCenter: parent.horizontalCenter
        y: 416
        text: (screen.activeIndex + 1) + " / " + screen.profileCount
        textFormat: Text.PlainText
        color: Theme.gray7
        font.family: Theme.fontMono
        font.pixelSize: 13
        font.letterSpacing: 1.2
    }
}
