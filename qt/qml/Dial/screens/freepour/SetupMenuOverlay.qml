// 4-card rotary Press Setup picker (Brewer · Server · Water Temp · Weigh Coffee + Back)
// Opened from the 0-click Ready screen when the user presses the dial.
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
    property int menuIndex: 0
    property string editingKey: ""        // "" | "brewer" | "weigh_brewer_base" | "weigh_brewer_dry" | "server" | "temperature"
    property int draftTempC: 93
    property int draftBrewerIdx: 0
    property int draftVesselIdx: 0
    property real weighBaseG: 0
    property var pendingBrewer: null

    signal closeRequested()
    signal applyUpdate(var payload)

    function handleContext() {
        if (editingKey === "weigh_brewer_base" || editingKey === "weigh_brewer_dry") {
            // Skip dry weighing and select brewer without weight
            if (pendingBrewer) {
                applyUpdate({
                    brewerId: pendingBrewer.id,
                    brewerLabel: pendingBrewer.label,
                    brewerWeightG: 0
                })
            }
            editingKey = ""
            pendingBrewer = null
            return
        }
        if (editingKey !== "") {
            editingKey = ""
            return
        }
        closeRequested()
    }

    function handleTare() {
        if (editingKey === "brewer") {
            const chosen = brewers[draftBrewerIdx]
            if (chosen) {
                pendingBrewer = chosen
                weighBaseG = session ? Number(session.weightG || 0) : 0
                editingKey = "weigh_brewer_base"
            }
        }
    }

    readonly property var brewers: (equipment && Array.isArray(equipment.brewers)) ? equipment.brewers : []
    readonly property var vessels: (equipment && Array.isArray(equipment.vessels)) ? equipment.vessels : []

    function open() {
        editingKey = ""
        menuIndex = 0
        draftTempC = session && Number(session.temperatureC) > 0 ? Math.round(session.temperatureC) : 93
        if (session && session.brewerId && brewers.length > 0) {
            const bi = brewers.findIndex(b => b && b.id === session.brewerId)
            draftBrewerIdx = bi >= 0 ? bi : 0
        } else {
            draftBrewerIdx = 0
        }
        if (session && session.vesselId && vessels.length > 0) {
            const vi = vessels.findIndex(v => v && v.id === session.vesselId)
            draftVesselIdx = vi >= 0 ? vi : 0
        } else {
            draftVesselIdx = 0
        }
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
    }

    function handleClick() {
        if (editingKey === "") {
            const item = Geo.SETUP_MENU_ITEMS[menuIndex]
            if (!item || item.key === "done") {
                closeRequested()
                return
            }
            editingKey = item.key
            return
        }
        if (editingKey === "temperature") {
            applyUpdate({ temperatureC: draftTempC })
            editingKey = ""
            return
        }
        if (editingKey === "brewer") {
            const chosen = brewers[draftBrewerIdx]
            if (chosen) {
                const w = Number(chosen.effectiveWeightG || chosen.weightG || 0)
                if (w <= 0) {
                    // Uncalibrated catalog dripper -> open 2-reading dry weigh card!
                    pendingBrewer = chosen
                    weighBaseG = session ? Number(session.weightG || 0) : 0
                    editingKey = "weigh_brewer_base"
                    return
                }
                applyUpdate({
                    brewerId: chosen.id,
                    brewerLabel: chosen.label,
                    brewerWeightG: w
                })
            }
            editingKey = ""
            return
        }
        if (editingKey === "weigh_brewer_base") {
            weighBaseG = session ? Number(session.weightG || 0) : 0
            editingKey = "weigh_brewer_dry"
            return
        }
        if (editingKey === "weigh_brewer_dry") {
            const liveW = session ? Number(session.weightG || 0) : 0
            const deltaG = Geo.roundTenth(Math.max(0, liveW - weighBaseG))
            if (pendingBrewer && deltaG >= 10) {
                applyUpdate({
                    brewerId: pendingBrewer.id,
                    brewerLabel: pendingBrewer.label,
                    brewerWeightG: deltaG,
                    saveBrewerWeight: true
                })
            }
            pendingBrewer = null
            editingKey = ""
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
            editingKey = ""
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
            return vessels.length > 0 ? "Auto-detect" : "Auto on rig"
        }
        if (key === "temperature") {
            return Math.round(Number(session ? session.temperatureC : draftTempC)) + "°C"
        }
        if (key === "weigh_coffee") {
            return "Tare & weigh dose"
        }
        return "Return to Ready"
    }

    // ---- Main 4-card + Back list view
    Item {
        anchors.fill: parent
        visible: overlay.editingKey === ""

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 38
            text: "BREW SETUP"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.DemiBold
            font.letterSpacing: 2
        }

        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 78
            width: 356
            spacing: 10

            Repeater {
                model: Geo.SETUP_MENU_ITEMS
                Rectangle {
                    required property int index
                    required property var modelData
                    readonly property bool selected: index === overlay.menuIndex
                    width: 356
                    height: 62
                    radius: 14
                    color: selected ? "#14382c" : "#15191d"
                    border.color: selected ? "#34d399" : "#283038"
                    border.width: selected ? 2 : 1

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: selected ? "#ffffff" : "#cbd5e1"
                        font.family: Theme.fontRegular
                        font.pixelSize: 18
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        width: 170
                        horizontalAlignment: Text.AlignRight
                        elide: Text.ElideRight
                        text: overlay.subtitleFor(modelData.key)
                        color: selected ? "#34d399" : "#94a3b8"
                        font.family: Theme.fontMono
                        font.pixelSize: 18
                    }
                }
            }
        }
    }

    // ---- Sub-editor view (Brewer / Server / Temperature / Weigh Coffee)
    Item {
        anchors.fill: parent
        visible: overlay.editingKey !== ""

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 64
            text: overlay.editingKey === "brewer" ? "SELECT DRIPPER"
                : overlay.editingKey === "weigh_brewer_base" ? "WEIGH DRIPPER · 1/2"
                : overlay.editingKey === "weigh_brewer_dry" ? "PLACE DRY DRIPPER"
                : overlay.editingKey === "server" ? "SELECT SERVER"
                : "WATER TEMPERATURE"
            color: "#94a3b8"
            font.family: Theme.fontRegular
            font.pixelSize: 20
            font.weight: Font.DemiBold
            font.letterSpacing: 2
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 158
            width: 380
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: {
                if (overlay.editingKey === "temperature") return overlay.draftTempC + "°C"
                if (overlay.editingKey === "brewer") {
                    const b = overlay.brewers[overlay.draftBrewerIdx]
                    return b ? b.label : "No saved drippers"
                }
                if (overlay.editingKey === "server") {
                    const v = overlay.vessels[overlay.draftVesselIdx]
                    return v ? v.name : "Auto-detected"
                }
                if (overlay.editingKey === "weigh_brewer_base") {
                    return Math.max(0, Number(overlay.session ? overlay.session.weightG : 0)).toFixed(1) + "g"
                }
                const delta = Math.max(0, Number(overlay.session ? overlay.session.weightG : 0) - overlay.weighBaseG)
                return "+" + delta.toFixed(1) + "g"
            }
            color: "#ffffff"
            font.family: overlay.editingKey === "temperature" || overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry" ? Theme.fontMono : Theme.fontRegular
            font.pixelSize: overlay.editingKey === "temperature" || overlay.editingKey === "weigh_brewer_base" || overlay.editingKey === "weigh_brewer_dry" ? 74 : 34
            font.weight: Font.Light
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 266
            text: {
                if (overlay.editingKey === "brewer") {
                    const b = overlay.brewers[overlay.draftBrewerIdx]
                    if (!b) return "Syncing drippers"
                    const pos = (overlay.draftBrewerIdx + 1) + "/" + overlay.brewers.length + " · "
                    const w = Math.round(Number(b.effectiveWeightG || b.weightG || 0))
                    if (w <= 0) return pos + "Weigh once →"
                    return pos + (b.isEstimate ? "~" : "") + w + "g" + (b.isEstimate ? " est." : "")
                }
                if (overlay.editingKey === "weigh_brewer_base") return "CLEAR SCALE OR KEEP CUP"
                if (overlay.editingKey === "weigh_brewer_dry") return "DRY & EMPTY DRIPPER"
                if (overlay.editingKey === "server") {
                    const v = overlay.vessels[overlay.draftVesselIdx]
                    return v ? (Math.round(Number(v.weightG || 0)) + "g") : "Calculated from rig"
                }
                return "TURN DIAL TO ADJUST"
            }
            color: "#34d399"
            font.family: Theme.fontMono
            font.pixelSize: 20
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 368
            text: overlay.editingKey === "weigh_brewer_base" ? "PRESS TO LOCK BASE · ⋯ SKIP"
                : overlay.editingKey === "weigh_brewer_dry" ? "PRESS TO SAVE · ⋯ SKIP"
                : "PRESS DIAL TO CONFIRM"
            color: "#e7e3da"
            font.family: Theme.fontRegular
            font.pixelSize: 18
            font.weight: Font.DemiBold
            font.letterSpacing: 1
        }
    }
}
