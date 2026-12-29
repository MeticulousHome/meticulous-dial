// Brew Setup editors (Brewer · Server · Water Temp · Highlight) + optional 6-row menu.
// Opened via Quick Settings (Context button) or a long dial press during setup.
// Every label and value enforces the >= 18px readability floor on the 480x480 OLED.
import QtQuick
import Dial
import "DialRingGeometry.js" as Geo

Rectangle {
    id: overlay
    anchors.fill: parent
    color: "#f2090b0c"

    property var session: null
    property var equipment: ({ brewers: [], vessels: [] })
    property string highlightColorId: Geo.DEFAULT_HIGHLIGHT_ID
    property int menuIndex: 0
    property string editingKey: ""        // "" | "brewer" | "weigh_brewer_base" | "weigh_brewer_dry" | "server" | "temperature" | "highlight"
    property bool singleEditorMode: false
    property bool awaitingPressDown: false
    property bool returnToBubbleOnClose: false
    property int draftTempC: 93
    property int draftBrewerIdx: 0
    property int draftVesselIdx: 0
    property int draftHighlightIdx: 0
    property real weighBaseG: 0
    property var pendingBrewer: null

    readonly property var savedHighlight: Geo.highlightById(highlightColorId)
    readonly property var draftHighlight: Geo.HIGHLIGHT_COLORS[Math.max(0, Math.min(Geo.HIGHLIGHT_COLORS.length - 1, draftHighlightIdx))] || savedHighlight
    readonly property var activeHighlight: editingKey === "highlight" ? draftHighlight : savedHighlight

    signal closeRequested()
    signal abortRequested()
    signal applyUpdate(var payload)
    signal selectHighlightColor(string colorId)

    function finishEditor() {
        editingKey = ""
        pendingBrewer = null
        if (singleEditorMode) {
            singleEditorMode = false
            closeRequested()
        }
    }

    function handleTare() {
        if (editingKey === "weigh_brewer_base" || editingKey === "weigh_brewer_dry") {
            // Skip dry weighing and select brewer without weight
            if (pendingBrewer) {
                applyUpdate({
                    brewerId: pendingBrewer.id,
                    brewerLabel: pendingBrewer.label,
                    brewerWeightG: 0
                })
            }
            finishEditor()
            return
        }
        if (editingKey === "brewer") {
            const chosen = brewers[draftBrewerIdx]
            if (chosen) {
                pendingBrewer = chosen
                weighBaseG = currentScaleWeightG
                editingKey = "weigh_brewer_base"
            }
            return
        }
        if (editingKey !== "") {
            finishEditor()
            return
        }
        closeRequested()
    }

    readonly property var brewers: (equipment && Array.isArray(equipment.brewers)) ? equipment.brewers : []
    readonly property var vessels: (equipment && Array.isArray(equipment.vessels)) ? equipment.vessels : []
    readonly property real currentScaleWeightG: session
        ? Number(session.weightG || 0)
        : Number(Stats.sensors && Stats.sensors.w !== undefined ? Stats.sensors.w : 0)

    function open(initialKey, fromBubblePress) {
        const key = (typeof initialKey === "string") ? initialKey : ""
        singleEditorMode = key.length > 0
        awaitingPressDown = !!fromBubblePress
        returnToBubbleOnClose = !!fromBubblePress
        editingKey = key
        menuIndex = 0
        draftTempC = session && Number(session.temperatureC) > 0
            ? Math.round(session.temperatureC)
            : (PourOverSession.defaultTemperatureC > 0 ? Math.round(PourOverSession.defaultTemperatureC) : 93)
        const curBrewerId = (session && session.brewerId) ? session.brewerId : PourOverSession.defaultBrewerId
        if (curBrewerId && brewers.length > 0) {
            const bi = brewers.findIndex(b => b && b.id === curBrewerId)
            draftBrewerIdx = bi >= 0 ? bi : 0
        } else {
            draftBrewerIdx = 0
        }
        const curVesselId = (session && session.vesselId) ? session.vesselId : null
        const curVesselName = (session && session.vesselName) ? session.vesselName : PourOverSession.defaultVesselName
        if (vessels.length > 0 && (curVesselId || curVesselName)) {
            const vi = vessels.findIndex(v => v && ((curVesselId && v.id === curVesselId) || (curVesselName && v.name === curVesselName)))
            draftVesselIdx = vi >= 0 ? vi : 0
        } else {
            draftVesselIdx = 0
        }
        const hi = Geo.HIGHLIGHT_COLORS.findIndex(c => c.id === highlightColorId)
        draftHighlightIdx = hi >= 0 ? hi : 0
    }

    function handlePressDown() {
        awaitingPressDown = false
    }

    function handleTurn(direction) {
        if (editingKey === "") {
            const count = Geo.SETUP_MENU_ITEMS.length
            menuIndex = direction === "left" ? Math.max(0, menuIndex - 1) : Math.min(count - 1, menuIndex + 1)
            return
        }
        if (editingKey === "temperature") {
            draftTempC = Geo.stepTemperatureC(draftTempC, direction)
            return
        }
        if (editingKey === "brewer" && brewers.length > 0) {
            const cur = brewers[draftBrewerIdx] ? brewers[draftBrewerIdx].id : null
            draftBrewerIdx = Geo.cycleEquipmentIndex(brewers, cur, direction)
            return
        }
        if (editingKey === "server" && vessels.length > 0) {
            const cur = vessels[draftVesselIdx] ? vessels[draftVesselIdx].id : null
            draftVesselIdx = Geo.cycleEquipmentIndex(vessels, cur, direction)
            return
        }
        if (editingKey === "highlight") {
            const cur = Geo.HIGHLIGHT_COLORS[draftHighlightIdx] ? Geo.HIGHLIGHT_COLORS[draftHighlightIdx].id : Geo.DEFAULT_HIGHLIGHT_ID
            draftHighlightIdx = Geo.cycleHighlightIndex(cur, direction)
            return
        }
    }

    function handleClick() {
        if (awaitingPressDown) {
            // Swallow the trailing ENCODER_PUSH emitted after a QuickSettings/PourOverSetup pressDown.
            awaitingPressDown = false
            return
        }
        if (editingKey === "") {
            const item = Geo.SETUP_MENU_ITEMS[menuIndex]
            if (!item || item.key === "done") {
                closeRequested()
                return
            }
            if (item.key === "exit") {
                abortRequested()
                return
            }
            if (item.key === "highlight") {
                const hi = Geo.HIGHLIGHT_COLORS.findIndex(c => c.id === highlightColorId)
                draftHighlightIdx = hi >= 0 ? hi : 0
            }
            editingKey = item.key
            return
        }
        if (editingKey === "highlight") {
            const chosen = Geo.HIGHLIGHT_COLORS[draftHighlightIdx]
            if (chosen) {
                selectHighlightColor(chosen.id)
            }
            finishEditor()
            return
        }
        if (editingKey === "temperature") {
            applyUpdate({ temperatureC: draftTempC })
            finishEditor()
            return
        }
        if (editingKey === "brewer") {
            const chosen = brewers[draftBrewerIdx]
            if (chosen) {
                const w = Number(chosen.effectiveWeightG || chosen.weightG || 0)
                if (w <= 0) {
                    // Uncalibrated catalog dripper -> open 2-reading dry weigh card!
                    pendingBrewer = chosen
                    weighBaseG = currentScaleWeightG
                    editingKey = "weigh_brewer_base"
                    return
                }
                applyUpdate({
                    brewerId: chosen.id,
                    brewerLabel: chosen.label,
                    brewerWeightG: w
                })
            }
            finishEditor()
            return
        }
        if (editingKey === "weigh_brewer_base") {
            weighBaseG = currentScaleWeightG
            editingKey = "weigh_brewer_dry"
            return
        }
        if (editingKey === "weigh_brewer_dry") {
            const liveW = currentScaleWeightG
            const deltaG = Geo.roundTenth(Math.max(0, liveW - weighBaseG))
            if (!pendingBrewer || deltaG < 10) {
                // Keep waiting until the dry dripper is placed on the scale (>= 10g).
                return
            }
            applyUpdate({
                brewerId: pendingBrewer.id,
                brewerLabel: pendingBrewer.label,
                brewerWeightG: deltaG,
                saveBrewerWeight: true
            })
            finishEditor()
            return
        }
        if (editingKey === "server") {
            const chosen = vessels[draftVesselIdx]
            if (chosen) {
                applyUpdate({
                    vesselName: chosen.name,
                    serverWeightG: Number(chosen.weightG || 0)
                })
            }
            finishEditor()
            return
        }
    }

    function subtitleFor(key) {
        if (key === "brewer") {
            if (session && session.brewerLabel) {
                return session.brewerLabel + " (" + Math.round(Number(session.brewerWeightG || 0)) + "g)"
            }
            return brewers.length > 0 ? "Select brewer" : "No saved brewer"
        }
        if (key === "server") {
            if (session && session.vesselName) {
                return session.vesselName + " (" + Math.round(Number(session.serverWeightG || 0)) + "g)"
            }
            if (session && session.serverWeightG !== null && session.serverWeightG !== undefined) {
                return "Auto (" + Math.round(Number(session.serverWeightG)) + "g)"
            }
            return vessels.length > 0 ? "Auto-detect" : "Auto"
        }
        if (key === "temperature") {
            return Math.round(Number(session ? session.temperatureC : draftTempC)) + "°C"
        }
        if (key === "highlight") {
            return savedHighlight.label
        }
        if (key === "exit") {
            return "Cancel"
        }
        return "Back to setup"
    }

    // ---- Main 6-card list view (fits cleanly inside 480x480 OLED circle: y=72..390, width=326)
    Item {
        anchors.fill: parent
        visible: overlay.editingKey === ""

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 34
            text: "BREW SETUP"
            color: Theme.gray7
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.DemiBold
            font.letterSpacing: 2
        }

        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 72
            width: 326
            spacing: 6

            Repeater {
                model: Geo.SETUP_MENU_ITEMS
                Rectangle {
                    id: rowCard
                    required property int index
                    required property var modelData
                    readonly property bool selected: index === overlay.menuIndex
                    readonly property bool isHighlightRow: modelData.key === "highlight"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(326, Geo.safeChordWidth(72 + index * 54, 48, false))
                    height: 48
                    radius: 13
                    color: rowCard.selected ? overlay.activeHighlight.tint : Theme.gray1
                    border.color: rowCard.selected ? overlay.activeHighlight.color : Theme.gray3
                    border.width: rowCard.selected ? 2 : 1

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        text: rowCard.modelData.label
                        color: rowCard.selected ? Theme.white : Theme.gray9
                        font.family: Theme.fontRegular
                        font.pixelSize: 18
                        font.weight: Font.DemiBold
                    }

                    Row {
                        anchors.right: parent.right
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        Rectangle {
                            visible: rowCard.isHighlightRow
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 14
                            radius: 7
                            color: overlay.savedHighlight.color
                            border.color: "#ffffff"
                            border.width: 1
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: rowCard.isHighlightRow ? 132 : 154
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideRight
                            text: overlay.subtitleFor(rowCard.modelData.key)
                            color: rowCard.selected ? overlay.activeHighlight.color : Theme.gray7
                            font.family: Theme.fontMono
                            font.pixelSize: 18
                        }
                    }
                }
            }
        }
    }

    // ---- Fun live Highlight Color picker (`editingKey === "highlight"`)
    Item {
        anchors.fill: parent
        visible: overlay.editingKey === "highlight"

        // Live glowing 300-degree ring preview in the hovered highlight color!
        PourOverRing {
            progressFraction: 0.78
            notches: [
                { angleDeg: Geo.angleForFraction(0.24), active: false, passed: true },
                { angleDeg: Geo.angleForFraction(0.62), active: false, passed: true },
                { angleDeg: Geo.angleForFraction(1.0), active: true, passed: false }
            ]
            progressColor: overlay.draftHighlight.color
            passedNotchColor: overlay.draftHighlight.color
            activeNotchColor: overlay.draftHighlight.id === "gold" ? "#ffffff" : "#f59e0b"
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 66
            text: "HIGHLIGHT COLOR"
            color: Theme.gray7
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.DemiBold
            font.letterSpacing: 2
        }

        // Big glowing color swatch + color name
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 112
            width: 52
            height: 52
            radius: 26
            color: overlay.draftHighlight.color
            border.color: "#ffffff"
            border.width: 2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 178
            width: 340
            horizontalAlignment: Text.AlignHCenter
            text: overlay.draftHighlight.label
            color: overlay.draftHighlight.color
            font.family: Theme.fontRegular
            font.pixelSize: 34
            font.weight: Font.DemiBold
        }

        // 7-dot palette selector strip
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 234
            spacing: 14

            Repeater {
                model: Geo.HIGHLIGHT_COLORS
                Rectangle {
                    required property int index
                    required property var modelData
                    readonly property bool isCurrent: index === overlay.draftHighlightIdx
                    anchors.verticalCenter: parent.verticalCenter
                    width: isCurrent ? 26 : 18
                    height: isCurrent ? 26 : 18
                    radius: width / 2
                    color: modelData.color
                    border.color: isCurrent ? "#ffffff" : "transparent"
                    border.width: isCurrent ? 3 : 0
                }
            }
        }

        // Fixed semantic pair preview (Weight Orange + Water Blue)
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 284
            spacing: 10

            Text {
                text: "15g"
                color: Geo.WEIGHT_ORANGE
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.weight: Font.DemiBold
            }
            Text {
                text: "·"
                color: Theme.gray5
                font.family: Theme.fontMono
                font.pixelSize: 20
            }
            Text {
                text: "1:16 → 240g"
                color: Geo.WATER_BLUE
                font.family: Theme.fontMono
                font.pixelSize: 20
                font.weight: Font.DemiBold
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 340
            text: "PRESS DIAL TO SAVE"
            color: "#e7e3da"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.DemiBold
            font.letterSpacing: 0.8
        }
    }

    // ---- Sub-editor view (Brewer / Server / Temperature)
    Item {
        anchors.fill: parent
        visible: overlay.editingKey !== "" && overlay.editingKey !== "highlight"

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 54
            width: Geo.safeChordWidth(y, 24, false)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: overlay.editingKey === "brewer" ? "SELECT BREWER"
                : overlay.editingKey === "weigh_brewer_base" ? "WEIGH BREWER · 1/2"
                : overlay.editingKey === "weigh_brewer_dry" ? "WEIGH BREWER · 2/2"
                : overlay.editingKey === "server" ? "SELECT SERVER"
                : "WATER TEMPERATURE"
            color: Theme.gray7
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.DemiBold
            font.letterSpacing: 2
        }

        Text {
            visible: overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 94
            width: Geo.safeChordWidth(y, 24, false)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: overlay.editingKey === "weigh_brewer_base"
                ? "REMOVE BREWER (SERVER OK)"
                : "PLACE EMPTY DRY BREWER"
            color: overlay.activeHighlight.color
            font.family: Theme.fontRegular
            font.pixelSize: 19
            font.weight: Font.DemiBold
            font.letterSpacing: 0.6
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: (overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry") ? 140 : 158
            width: Geo.safeChordWidth(y, 76, false)
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: {
                if (overlay.editingKey === "temperature") return overlay.draftTempC + "°C"
                if (overlay.editingKey === "brewer") {
                    const b = overlay.brewers[overlay.draftBrewerIdx]
                    return b ? b.label : "No saved brewers"
                }
                if (overlay.editingKey === "server") {
                    const v = overlay.vessels[overlay.draftVesselIdx]
                    return v ? v.name : "Auto-detected"
                }
                if (overlay.editingKey === "weigh_brewer_base") {
                    return Math.max(0, overlay.currentScaleWeightG).toFixed(1) + "g"
                }
                const delta = Math.max(0, overlay.currentScaleWeightG - overlay.weighBaseG)
                return "+" + delta.toFixed(1) + "g"
            }
            color: {
                if (overlay.editingKey === "weigh_brewer_dry") {
                    const delta = Math.max(0, overlay.currentScaleWeightG - overlay.weighBaseG)
                    return delta >= 10 ? Geo.WEIGHT_ORANGE : "#ffffff"
                }
                if (overlay.editingKey === "weigh_brewer_base") return Geo.WEIGHT_ORANGE
                return "#ffffff"
            }
            font.family: overlay.editingKey === "temperature" || overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry" ? Theme.fontMono : Theme.fontRegular
            font.pixelSize: overlay.editingKey === "temperature" || overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry" ? 74 : 34
            font.weight: Font.Light
        }

        Text {
            visible: overlay.editingKey !== "weigh_brewer_base" && overlay.editingKey !== "weigh_brewer_dry"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 256
            text: {
                if (overlay.editingKey === "brewer") {
                    const b = overlay.brewers[overlay.draftBrewerIdx]
                    if (!b) return "Syncing brewers"
                    const pos = (overlay.draftBrewerIdx + 1) + "/" + overlay.brewers.length + " · "
                    const w = Math.round(Number(b.effectiveWeightG || b.weightG || 0))
                    if (w <= 0) return pos + "Needs dry weigh →"
                    return pos + (b.isEstimate ? "~" : "") + w + "g" + (b.isEstimate ? " est." : "")
                }
                if (overlay.editingKey === "server") {
                    const v = overlay.vessels[overlay.draftVesselIdx]
                    return v ? (Math.round(Number(v.weightG || 0)) + "g") : "From Brewer + Server"
                }
                return "TURN DIAL TO ADJUST"
            }
            color: overlay.activeHighlight.color
            font.family: Theme.fontMono
            font.pixelSize: 20
        }

        // Primary CTA pill for brewer calibration steps
        Rectangle {
            visible: overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 266
            width: 316
            height: 46
            radius: 23
            color: {
                if (overlay.editingKey === "weigh_brewer_dry") {
                    const delta = Math.max(0, overlay.currentScaleWeightG - overlay.weighBaseG)
                    return delta >= 10 ? overlay.activeHighlight.color : Theme.gray2
                }
                return overlay.activeHighlight.color
            }

            Text {
                anchors.centerIn: parent
                text: {
                    if (overlay.editingKey === "weigh_brewer_base") return "PRESS DIAL · ZERO SCALE"
                    const delta = Math.max(0, overlay.currentScaleWeightG - overlay.weighBaseG)
                    return delta >= 10
                        ? ("PRESS DIAL · SAVE " + Math.round(delta) + "g")
                        : "PLACE BREWER ON SCALE"
                }
                color: {
                    if (overlay.editingKey === "weigh_brewer_dry") {
                        const delta = Math.max(0, overlay.currentScaleWeightG - overlay.weighBaseG)
                        return delta >= 10 ? overlay.activeHighlight.onColor : Theme.gray9
                    }
                    return overlay.activeHighlight.onColor
                }
                font.family: Theme.fontRegular
                font.pixelSize: 19
                font.weight: Font.Bold
                font.letterSpacing: 0.6
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 332
            text: overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry"
                ? "TARE BUTTON · SKIP"
                : "PRESS DIAL TO CONFIRM"
            color: "#e7e3da"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.DemiBold
            font.letterSpacing: 0.8
        }

        Text {
            visible: overlay.editingKey === "brewer"
            anchors.horizontalCenter: parent.horizontalCenter
            y: 366
            text: "TARE BUTTON · RE-WEIGH"
            color: Theme.gray7
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.Medium
        }
    }
}
