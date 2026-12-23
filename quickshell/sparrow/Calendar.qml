pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import Quickshell
import "Singletons"

/**
 * Calendar surface: a structured two-card composition pairing a Weather module
 * on the left with a crisp Month grid on the right, plus a slide-out Event
 * editor card when a day is selected. Preserves Weather's W1 state machine,
 * Events span/recurrence support, and Ame ring/soul targeting.
 */
PillSurface {
    id: root

    mTop: 16
    mLeft: 18
    mRight: 18
    mBottom: 16

    readonly property var loc: Qt.locale("en_US")

    readonly property date today: sysClock.date
    property int viewYear: today.getFullYear()
    property int viewMonth: today.getMonth()

    readonly property int offset: firstWeekdayOffset(viewYear, viewMonth)
    readonly property int monthLen: daysInMonth(viewYear, viewMonth)
    readonly property int rows: Math.ceil((offset + monthLen) / 7)

    readonly property real cellH: 24 * s
    readonly property real rowGap: 2 * s

    readonly property real gridW: 282 * s
    readonly property real weatherW: 152 * s
    readonly property real editorW: 206 * s
    readonly property real gutter: 16 * s

    readonly property bool weatherShown: true
    readonly property bool editorShown: selectedDate.length > 0

    property string selectedDate: ""
    property string selEndDate: ""
    property bool pickingEnd: false
    property int hoverDay: 0

    readonly property string rangeEndKey: pickingEnd && hoverDay > 0 ? dateKey(hoverDay) : selEndDate
    readonly property string rangeLo: {
        if (selectedDate.length === 0) return "";
        var b = rangeEndKey;
        if (b.length === 0) return selectedDate;
        return selectedDate < b ? selectedDate : b;
    }
    readonly property string rangeHi: {
        if (selectedDate.length === 0) return "";
        var b = rangeEndKey;
        if (b.length === 0) return selectedDate;
        return selectedDate < b ? b : selectedDate;
    }
    function inRange(key) {
        return key.length > 0 && rangeLo.length > 0 && key >= rangeLo && key <= rangeHi;
    }

    function fmtDay(key, dow) {
        var p = key.split("-");
        var d = new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]));
        return loc.toString(d, dow ? "ddd d MMM" : "d MMM");
    }

    function fmtSpan(loKey, hiKey) {
        var lp = loKey.split("-");
        var hp = hiKey.split("-");
        if (lp[0] === hp[0] && lp[1] === hp[1]) {
            var d = new Date(Number(lp[0]), Number(lp[1]) - 1, Number(lp[2]));
            return Number(lp[2]) + "–" + Number(hp[2]) + " " + loc.toString(d, "MMM");
        }
        return fmtDay(loKey, false) + " – " + fmtDay(hiKey, false);
    }

    readonly property real gridHeight: grid.y + rows * cellH + (rows - 1) * rowGap + (pickingEnd ? 22 * s : 2 * s)

    implicitWidth: gridW
        + (weatherShown ? weatherW + gutter : 0)
        + (editorShown ? editorW + gutter : 0)

    implicitHeight: Math.max(gridHeight, weatherShown ? wxCol.implicitHeight + 24 * s : 0,
                             editorShown ? edCol.implicitHeight + 24 * s : 0)

    readonly property bool todayVisible: viewMonth === today.getMonth()
        && viewYear === today.getFullYear()

    readonly property bool selectedInView: selectedDate.length > 0
        && Number(selectedDate.split("-")[1]) === viewMonth + 1
        && Number(selectedDate.split("-")[0]) === viewYear
    readonly property int focusDay: selectedInView
        ? Number(selectedDate.split("-")[2])
        : (todayVisible ? today.getDate() : 0)
    readonly property bool focused: focusDay > 0
    readonly property int focusIndex: offset + focusDay - 1
    readonly property real cellW: grid.width / 7
    readonly property real focusX: gridPane.x + grid.x + (focusIndex % 7 + 0.5) * cellW
    readonly property real focusY: gridPane.y + grid.y + (Math.floor(focusIndex / 7) + 0.5) * (cellH + rowGap) - rowGap / 2

    readonly property point soulPoint: {
        void width;
        void height;
        return monthLabel.mapToItem(root, -8 * s, monthLabel.height / 2);
    }

    ameForm: focused ? "ring" : "soul"
    amePoint: focused ? Qt.point(focusX, focusY) : soulPoint

    SystemClock {
        id: sysClock
        precision: SystemClock.Minutes
    }

    function firstWeekdayOffset(year, month) {
        var d = new Date(year, month, 1).getDay();
        return (d + 6) % 7;
    }

    function daysInMonth(year, month) {
        return new Date(year, month + 1, 0).getDate();
    }

    function isToday(day) {
        return day === today.getDate()
            && viewMonth === today.getMonth()
            && viewYear === today.getFullYear();
    }

    function dateKey(day) {
        var m = viewMonth + 1;
        var mm = m < 10 ? "0" + m : "" + m;
        var dd = day < 10 ? "0" + day : "" + day;
        return viewYear + "-" + mm + "-" + dd;
    }

    function shiftMonth(delta) {
        var m = viewMonth + delta;
        var y = viewYear;
        while (m < 0) { m += 12; y -= 1; }
        while (m > 11) { m -= 12; y += 1; }
        viewMonth = m;
        viewYear = y;
        hoverDay = 0;
        if (!pickingEnd) {
            selectedDate = "";
            selEndDate = "";
        }
    }

    function resetToday() {
        viewYear = today.getFullYear();
        viewMonth = today.getMonth();
        selectedDate = "";
        selEndDate = "";
        pickingEnd = false;
        hoverDay = 0;
    }

    function selectDay(day) {
        var key = dateKey(day);
        if (pickingEnd) {
            pickingEnd = false;
            hoverDay = 0;
            if (key === selectedDate)
                selEndDate = "";
            else if (key < selectedDate) {
                selEndDate = selectedDate;
                selectedDate = key;
            } else {
                selEndDate = key;
            }
            return;
        }
        if (selectedDate === key && selEndDate.length === 0) {
            selectedDate = "";
            return;
        }
        selectedDate = key;
        selEndDate = "";
    }

    onActiveChanged: if (active) resetToday()

    Rectangle {
        id: weather
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.weatherShown ? root.weatherW : 0
        radius: Theme.styleGroupRadius * root.s
        color: Theme.styleGroupBg
        border.width: 0
        clip: true
        visible: width > 1
        opacity: root.weatherShown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }

        Column {
            id: wxCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: (Theme.studio ? 12 : 4) * root.s
            spacing: 10 * root.s

            Item {
                width: parent.width
                height: Math.max(18, Math.round(20 * root.s))

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: Theme.studio ? "Weather" : "WEATHER"
                    textFormat: Text.PlainText
                    color: Theme.styleHeadingColor
                    font.family: Theme.font
                    font.pixelSize: Theme.px(Theme.studio ? 12 : 9.5, root.s, Theme.studio ? 11 : 9)
                    font.weight: Font.DemiBold
                    font.capitalization: Theme.styleHeadingCaps
                    font.letterSpacing: Theme.styleHeadingTracking * root.s
                }

                StatusChip {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    s: root.s
                    visible: Weather.ready && Weather.humidity >= 0 && !Weather.stale
                    glyph: "droplet"
                    text: Weather.humidity + "%"
                    tone: "muted"
                }

                StatusChip {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    s: root.s
                    visible: !Weather.ready || Weather.stale
                    text: Weather.ready ? "Stale"
                        : Weather.phase === "notFound" ? "Not found"
                        : Weather.phase === "offline" ? "Offline"
                        : Weather.configured ? "Loading" : "Off"
                    tone: Weather.phase === "notFound" || Weather.phase === "offline" ? "danger"
                        : Weather.stale ? "accent" : "muted"
                }
            }

            Column {
                visible: !Weather.ready
                width: parent.width
                spacing: 8 * root.s

                Rectangle {
                    width: 32 * root.s
                    height: 32 * root.s
                    radius: 9 * root.s
                    color: Theme.studio ? Theme.styleHoverBg : "transparent"
                    border.width: 0

                    GlyphIcon {
                        anchors.centerIn: parent
                        width: 17 * root.s
                        height: 17 * root.s
                        name: Weather.phase === "offline" || Weather.phase === "notFound" ? "cloud-fog" : "cloud"
                        color: Weather.phase === "notFound" || Weather.phase === "offline" ? Theme.danger : Theme.iconDim
                        stroke: 1.8
                    }
                }

                Text {
                    width: parent.width
                    text: Weather.phase === "notFound" ? "City not found"
                        : Weather.phase === "offline" ? "Forecast unavailable"
                        : Weather.phase === "locating" ? "Looking up city…"
                        : Weather.configured ? "Loading forecast…" : "Set a city for local weather"
                    textFormat: Text.PlainText
                    color: Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(11, root.s, 10)
                    font.weight: Font.DemiBold
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                }

                ActionButton {
                    id: retryWeather
                    visible: Weather.phase === "notFound" || Weather.phase === "offline"
                    s: root.s
                    compact: true
                    text: "Retry"
                    glyph: "reboot"
                    variant: "secondary"
                    onClicked: Weather.retry()
                }
            }

            Row {
                visible: Weather.ready
                width: parent.width
                spacing: 10 * root.s

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34 * root.s
                    height: 34 * root.s
                    radius: 9 * root.s
                    color: Theme.studio ? Qt.alpha(Theme.onGlow, 0.14) : "transparent"
                    border.width: 0

                    GlyphIcon {
                        anchors.centerIn: parent
                        width: 24 * root.s
                        height: 24 * root.s
                        name: Weather.glyphFor(Weather.codeNow, Weather.isDay)
                        color: Theme.todayWarm
                        stroke: 1.9
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, parent.width - 44 * root.s)
                    spacing: 1 * root.s

                    Text {
                        text: Weather.tempNow + "°"
                        textFormat: Text.PlainText
                        color: Theme.primaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(24, root.s, 18)
                        font.weight: Font.DemiBold
                        font.letterSpacing: -0.5 * root.s
                        font.features: { "tnum": 1 }
                    }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: Weather.labelFor(Weather.codeNow)
                        textFormat: Text.PlainText
                        color: Theme.secondaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(10, root.s, 9.5)
                        font.weight: Font.Medium
                    }
                }
            }

            /** Explicit clickable city pill; blank disables weather lookup entirely. */
            Rectangle {
                id: cityBox
                width: parent.width
                height: Math.max(24, Math.round(25 * root.s))
                radius: Theme.styleControlRadius * root.s
                color: cityBox.editing || cityArea.containsMouse ? Theme.styleHoverBg : "transparent"
                border.width: cityBox.editing ? 1.5 : (Theme.studio ? 0 : 1)
                border.color: cityBox.editing ? Qt.alpha(Theme.focusRing, 0.72) : Theme.hairSoft
                Behavior on color { ColorAnimation { duration: Motion.fast } }
                Behavior on border.color { ColorAnimation { duration: Motion.fast } }

                property bool editing: false

                Text {
                    id: cityText
                    visible: !cityBox.editing
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 8 * root.s
                    anchors.rightMargin: 8 * root.s
                    anchors.verticalCenter: parent.verticalCenter
                    text: Weather.city.length > 0 ? Weather.city : (Flags.weatherCity.trim() || "Choose city…")
                    textFormat: Text.PlainText
                    color: Weather.city.length > 0 || Flags.weatherCity.trim().length > 0
                        ? Theme.primaryText : Theme.mutedText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10, root.s, 9.5)
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                MouseArea {
                    id: cityArea
                    visible: !cityBox.editing
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        cityField.text = Flags.weatherCity;
                        cityBox.editing = true;
                        cityField.forceActiveFocus();
                        cityField.selectAll();
                    }
                }
                TextField {
                    id: cityField
                    visible: cityBox.editing
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 8 * root.s
                    anchors.rightMargin: 8 * root.s
                    anchors.verticalCenter: parent.verticalCenter
                    background: null
                    padding: 0
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.primaryText
                    font.family: Theme.font
                    font.pixelSize: Theme.px(10, root.s, 9.5)
                    font.weight: Font.DemiBold
                    placeholderText: "City name"
                    placeholderTextColor: Theme.mutedText
                    selectByMouse: true
                    selectionColor: Theme.accentContainer
                    selectedTextColor: Theme.accentContainerInk
                    onAccepted: {
                        Flags.weatherCity = text.trim();
                        cityBox.editing = false;
                    }
                    Keys.onEscapePressed: cityBox.editing = false
                    onActiveFocusChanged: if (!activeFocus) cityBox.editing = false
                }
            }

            Rectangle {
                visible: Weather.ready && Weather.daily.length > 0
                width: wxCol.width
                height: 1
                color: Theme.hairSoft
            }

            Row {
                id: dailyRow
                visible: Weather.ready && Weather.daily.length > 0
                width: wxCol.width
                spacing: 4 * root.s

                readonly property int cols: wxCol.width < 110 ? 3 : 4
                readonly property real colW: (width - spacing * (cols - 1)) / cols

                Repeater {
                    model: Weather.ready ? Weather.daily.slice(0, dailyRow.cols) : []

                    Rectangle {
                        id: dayCol
                        required property var modelData
                        width: dailyRow.colW
                        height: dayStack.implicitHeight + 6 * root.s
                        radius: Theme.styleControlRadius * root.s
                        color: "transparent"

                        Column {
                            id: dayStack
                            anchors.centerIn: parent
                            width: parent.width - 2 * root.s
                            spacing: 4 * root.s

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: dayCol.modelData.day
                                textFormat: Text.PlainText
                                color: Theme.sectionText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(9, root.s, 9)
                                font.weight: Font.DemiBold
                                font.capitalization: Font.AllUppercase
                                font.letterSpacing: 0.4 * root.s
                            }
                            GlyphIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 14 * root.s
                                height: 14 * root.s
                                name: Weather.glyphFor(dayCol.modelData.code, true)
                                color: Theme.secondaryText
                                stroke: 1.7
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: dayCol.modelData.temp + "°"
                                textFormat: Text.PlainText
                                color: Theme.primaryText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(10.5, root.s, 9.5)
                                font.weight: Font.DemiBold
                                font.features: { "tnum": 1 }
                            }
                            Text {
                                visible: dayCol.modelData.rh >= 0
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: dayCol.modelData.rh + "%"
                                textFormat: Text.PlainText
                                color: Theme.secondaryText
                                font.family: Theme.font
                                font.pixelSize: Theme.px(9, root.s, 9)
                                font.weight: Font.Medium
                                font.features: { "tnum": 1 }
                            }
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        visible: root.weatherShown && !Theme.studio
        anchors.left: weather.right
        anchors.leftMargin: Math.round(root.gutter / 2)
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 1
        color: Theme.hair
    }

    Item {
        id: gridPane
        anchors.left: root.weatherShown ? weather.right : parent.left
        anchors.leftMargin: root.weatherShown ? root.gutter : 0
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.gridW

        Item {
            id: header
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 22 * root.s

            Text {
                id: monthLabel
                anchors.left: parent.left
                anchors.leftMargin: 4 * root.s
                anchors.right: monthControls.left
                anchors.rightMargin: 8 * root.s
                anchors.verticalCenter: parent.verticalCenter
                text: root.loc.standaloneMonthName(root.viewMonth, Locale.LongFormat)
                    + " " + root.viewYear
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.primaryText
                font.family: Theme.font
                font.pixelSize: Theme.px(11, root.s, 10)
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 1.0 * root.s
                font.weight: Font.Bold
                font.features: { "tnum": 1 }
            }

            Row {
                id: monthControls
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4 * root.s

                ActionButton {
                    visible: !root.todayVisible
                    anchors.verticalCenter: parent.verticalCenter
                    s: root.s
                    compact: true
                    text: "Today"
                    variant: "secondary"
                    onClicked: root.resetToday()
                }

                Repeater {
                    model: [-1, 1]

                    Rectangle {
                        id: nav
                        required property int modelData
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24 * root.s
                        height: 24 * root.s
                        radius: Theme.styleControlRadius * root.s
                        color: navArea.containsMouse ? Theme.styleHoverBg : (Theme.studio ? Theme.styleGroupBg : "transparent")
                        border.width: 0
                        scale: navArea.pressed ? 0.94 : 1
                        Behavior on color { ColorAnimation { duration: Motion.fast } }
                        Behavior on scale { NumberAnimation { duration: Motion.fast } }

                        GlyphIcon {
                            anchors.centerIn: parent
                            width: 14 * root.s
                            height: 14 * root.s
                            name: nav.modelData < 0 ? "chevron-left" : "chevron-right"
                            color: navArea.containsMouse ? Theme.primaryText : Theme.iconDim
                            stroke: 2.0
                        }

                        MouseArea {
                            id: navArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.shiftMonth(nav.modelData)
                        }
                    }
                }
            }
        }

        Rectangle {
            id: weekdays
            anchors.top: header.bottom
            anchors.topMargin: 6 * root.s
            anchors.left: parent.left
            anchors.right: parent.right
            height: 22 * root.s
            radius: 0
            color: "transparent"
            border.width: 0

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: Theme.styleRowDivider
            }

            Row {
                anchors.fill: parent

                Repeater {
                    model: 7

                    Item {
                        id: wd
                        required property int index
                        readonly property bool weekend: index >= 5
                        width: parent.width / 7
                        height: parent.height

                        Text {
                            anchors.centerIn: parent
                            text: root.loc.standaloneDayName((wd.index + 1) % 7, Locale.NarrowFormat)
                            textFormat: Text.PlainText
                            color: wd.weekend ? Theme.accentText : Theme.mutedText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(9.5, root.s, 9)
                            font.weight: Font.Bold
                            font.letterSpacing: 0.4 * root.s
                        }
                    }
                }
            }
        }

        Grid {
            id: grid
            y: weekdays.y + weekdays.height + 6 * root.s
            anchors.left: parent.left
            anchors.right: parent.right
            columns: 7
            rowSpacing: root.rowGap
            columnSpacing: 0

            Repeater {
                model: root.rows * 7

                Item {
                    id: cell
                    required property int index
                    readonly property int weekday: index % 7
                    readonly property bool weekend: weekday >= 5
                    width: grid.width / 7
                    height: root.cellH

                    readonly property int dayNum: index - root.offset + 1
                    readonly property bool inMonth: dayNum >= 1 && dayNum <= root.monthLen
                    readonly property bool current: inMonth && root.isToday(dayNum)
                    readonly property string dayKey: inMonth ? root.dateKey(dayNum) : ""
                    readonly property bool hasEvent: inMonth && Events.hasEvents(cell.dayKey)
                    readonly property bool sel: inMonth && root.inRange(cell.dayKey)
                    readonly property bool selEdge: cell.sel
                        && (cell.dayKey === root.rangeLo || cell.dayKey === root.rangeHi)
                    readonly property int ghostNum: dayNum < 1
                        ? root.daysInMonth(root.viewYear, root.viewMonth - 1) + dayNum
                        : dayNum - root.monthLen

                    Rectangle {
                        anchors.centerIn: parent
                        width: 25 * root.s
                        height: 22 * root.s
                        radius: width / 2
                        color: cell.current ? (Theme.studio ? Theme.accentFill : "transparent")
                            : (cell.sel ? Qt.alpha(Theme.onGlow, 0.16)
                                : (cellArea.containsMouse && cell.inMonth ? Theme.styleHoverBg : "transparent"))
                        border.width: cell.current ? (Theme.studio ? 0 : 1.5) : (cell.selEdge ? 1.5 : (cell.sel ? 1 : 0))
                        border.color: cell.current || cell.selEdge ? Theme.onGlow
                            : (cell.sel ? Qt.alpha(Theme.onGlow, 0.30) : "transparent")
                        Behavior on color { ColorAnimation { duration: Motion.fast } }
                    }

                    Text {
                        id: dayNumber
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: cell.hasEvent ? -2 * root.s : 0
                        text: cell.inMonth ? cell.dayNum : cell.ghostNum
                        textFormat: Text.PlainText
                        color: cell.inMonth
                            ? (cell.current ? (Theme.studio ? Theme.accentFillInk : Theme.primaryText)
                                : (cell.weekend ? Theme.secondaryText : Theme.primaryText))
                            : Theme.disabledText
                        opacity: cell.inMonth ? 1 : 0.45
                        font.family: Theme.font
                        font.pixelSize: 11 * root.s
                        font.weight: cell.current || cell.hasEvent || cell.sel ? Font.DemiBold : Font.Normal
                        font.features: { "tnum": 1 }
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: dayNumber.bottom
                        anchors.topMargin: root.s
                        visible: cell.hasEvent
                        width: Math.max(3, 4 * root.s)
                        height: width
                        radius: width / 2
                        color: cell.current ? Theme.accentContainerInk : Theme.onGlow
                    }

                    MouseArea {
                        id: cellArea
                        anchors.fill: parent
                        hoverEnabled: true
                        enabled: cell.inMonth
                        cursorShape: cell.inMonth ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: if (cell.inMonth) root.selectDay(cell.dayNum)
                        onContainsMouseChanged: if (root.pickingEnd && cell.inMonth && containsMouse)
                            root.hoverDay = cell.dayNum
                    }
                }
            }
        }

        Text {
            anchors.horizontalCenter: grid.horizontalCenter
            anchors.top: grid.bottom
            anchors.topMargin: 6 * root.s
            visible: root.pickingEnd
            text: "Click the end day"
            textFormat: Text.PlainText
            color: Theme.accentText
            font.family: Theme.font
            font.pixelSize: Theme.px(9.5, root.s, 9)
            font.weight: Font.DemiBold
            font.letterSpacing: 0.4 * root.s
        }

        MouseArea {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: grid.bottom
            anchors.bottom: parent.bottom
            enabled: root.editorShown && !root.pickingEnd
            onClicked: {
                root.selectedDate = "";
                root.selEndDate = "";
                root.pickingEnd = false;
            }
        }
    }

    Rectangle {
        id: editor
        anchors.left: gridPane.right
        anchors.leftMargin: root.gutter
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: root.editorShown ? root.editorW : 0
        radius: Theme.styleGroupRadius * root.s
        color: Theme.styleGroupBg
        border.width: Theme.studio ? 0 : 1
        border.color: Theme.hairSoft
        clip: true
        visible: width > 1
        opacity: root.editorShown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Motion.standard; easing.type: Motion.easeStandard } }

        readonly property var dayEvents: root.selectedDate.length > 0
            ? Events.forDate(root.selectedDate) : []

        readonly property string heading: {
            if (root.selectedDate.length === 0)
                return "";
            if (root.selEndDate.length === 0)
                return root.fmtDay(root.selectedDate, true);
            return root.fmtSpan(root.rangeLo, root.rangeHi);
        }

        readonly property string spanLabel: root.selEndDate.length === 0
            ? root.fmtDay(root.selectedDate, false)
            : root.fmtSpan(root.rangeLo, root.rangeHi)

        property string mode: "allday"
        property string startVal: ""
        property string endVal: ""
        property string titleVal: ""
        property string recur: ""
        property bool recurManual: false

        function autoRecur() {
            if (!recurManual)
                recur = Events.isBirthday(titleVal) ? "year" : "";
        }

        function clearForm() {
            startVal = "";
            endVal = "";
            titleVal = "";
            recur = "";
            recurManual = false;
            startField.text = "";
            endField.text = "";
            titleField.text = "";
        }

        function cleanTime(t) {
            var v = t.trim();
            return /^\d{1,2}:\d{2}$/.test(v) ? v : "";
        }

        function commit() {
            if (titleVal.trim().length === 0)
                return;
            var t = editor.mode === "timed" ? editor.cleanTime(startVal) : "";
            var e = editor.mode === "timed" ? editor.cleanTime(endVal) : "";
            Events.add(root.selectedDate, editor.recur !== "" ? "" : root.selEndDate,
                       t, e, titleVal.trim(), editor.recur);
            clearForm();
            titleField.forceActiveFocus();
        }

        onWidthChanged: if (width < 1) { clearForm(); mode = "allday"; }

        Column {
            id: edCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12 * root.s
            spacing: 8 * root.s

            Text {
                width: parent.width
                text: editor.heading
                textFormat: Text.PlainText
                color: Theme.primaryText
                font.family: Theme.font
                font.pixelSize: Theme.px(11.5, root.s, 10.5)
                font.weight: Font.Bold
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.9 * root.s
                elide: Text.ElideRight
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.hairSoft
            }

            Item {
                width: parent.width
                height: edFlick.height

                Flickable {
                    id: edFlick
                    width: parent.width
                    height: Math.min(edList.implicitHeight, 210 * root.s)
                    contentHeight: edList.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    onContentHeightChanged: returnToBounds()

                    Column {
                        id: edList
                        width: edFlick.width
                        spacing: 4 * root.s

                        Text {
                            visible: editor.dayEvents.length === 0
                            text: "No events for this day"
                            textFormat: Text.PlainText
                            color: Theme.mutedText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(10.5, root.s, 9.5)
                            font.weight: Font.Medium
                        }

                        Repeater {
                            model: editor.dayEvents

                            Rectangle {
                                id: evRow
                                required property var modelData
                                width: edList.width
                                height: evBody.implicitHeight + 12 * root.s
                                radius: Motion.rSmall * root.s
                                color: evArea.hovered ? Theme.frameBg : Qt.alpha(Theme.cream, 0.03)
                                border.width: 1
                                border.color: Theme.hairSoft

                                readonly property string meta: {
                                    var datePart = "";
                                    if (evRow.modelData.endDate && evRow.modelData.endDate.length > 0)
                                        datePart = root.fmtSpan(evRow.modelData.date, evRow.modelData.endDate);
                                    var t = evRow.modelData.time || "";
                                    var e = evRow.modelData.endTime || "";
                                    var timePart = t.length === 0 ? "all day"
                                        : (e.length > 0 ? t + "–" + e : t);
                                    var base = datePart.length > 0 ? datePart + " · " + timePart : timePart;
                                    var r = evRow.modelData.recur;
                                    if (r === "year") return "every year · " + base;
                                    if (r === "month") return "every month · " + base;
                                    return base;
                                }

                                HoverHandler { id: evArea }

                                Column {
                                    id: evBody
                                    anchors.left: parent.left
                                    anchors.leftMargin: 8 * root.s
                                    anchors.right: evDel.left
                                    anchors.rightMargin: 6 * root.s
                                    anchors.top: parent.top
                                    anchors.topMargin: 6 * root.s
                                    spacing: 2 * root.s

                                    Text {
                                        text: evRow.modelData.text
                                        textFormat: Text.PlainText
                                        width: parent.width
                                        color: Theme.primaryText
                                        font.family: Theme.font
                                        font.pixelSize: Theme.px(11, root.s, 10)
                                        font.weight: Font.DemiBold
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 4
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: evRow.meta
                                        textFormat: Text.PlainText
                                        width: parent.width
                                        color: Theme.accentText
                                        font.family: Theme.font
                                        font.pixelSize: Theme.px(9.5, root.s, 9)
                                        font.weight: Font.DemiBold
                                        font.features: { "tnum": 1 }
                                        wrapMode: Text.Wrap
                                        elide: Text.ElideRight
                                    }
                                }

                                Item {
                                    id: evDel
                                    anchors.right: parent.right
                                    anchors.rightMargin: 7 * root.s
                                    anchors.top: parent.top
                                    anchors.topMargin: 7 * root.s
                                    width: 16 * root.s
                                    height: 16 * root.s
                                    opacity: evArea.hovered ? 1 : 0.45
                                    Behavior on opacity { NumberAnimation { duration: Motion.fast } }

                                    GlyphIcon {
                                        anchors.fill: parent
                                        name: "close"
                                        color: delArea.containsMouse ? Theme.danger : Theme.iconDim
                                        stroke: 1.7
                                    }

                                    MouseArea {
                                        id: delArea
                                        anchors.fill: parent
                                        anchors.margins: -5 * root.s
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Events.remove(evRow.modelData.id)
                                    }
                                }
                            }
                        }
                    }
                }

                ScrollCue { flick: edFlick; s: root.s }
                WheelScroller { anchors.fill: parent; s: root.s; flick: edFlick }
            }

            Rectangle {
                width: parent.width
                height: 1
                color: Theme.hairSoft
            }

            Row {
                width: parent.width
                spacing: 6 * root.s

                Rectangle {
                    width: parent.width - addBtn.width - 6 * root.s
                    height: 28 * root.s
                    radius: Motion.rSmall * root.s
                    color: Theme.frameBg
                    border.width: titleField.activeFocus ? 1.5 : 1
                    border.color: titleField.activeFocus ? Qt.alpha(Theme.focusRing, 0.72) : Theme.hairSoft

                    TextField {
                        id: titleField
                        anchors.fill: parent
                        anchors.leftMargin: 8 * root.s
                        anchors.rightMargin: 8 * root.s
                        background: null
                        padding: 0
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.primaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(11.5, root.s, 10.5)
                        placeholderText: "Add event…"
                        placeholderTextColor: Theme.mutedText
                        selectByMouse: true
                        selectionColor: Theme.accentContainer
                        selectedTextColor: Theme.accentContainerInk
                        onTextChanged: { editor.titleVal = text; editor.autoRecur(); }
                        Keys.onReturnPressed: editor.commit()
                    }
                }

                ActionButton {
                    id: addBtn
                    anchors.verticalCenter: parent.verticalCenter
                    s: root.s
                    compact: true
                    width: 28 * root.s
                    height: 28 * root.s
                    text: "+"
                    variant: editor.titleVal.trim().length > 0 ? "primary" : "secondary"
                    enabled: editor.titleVal.trim().length > 0
                    onClicked: editor.commit()
                }
            }

            SettingsSeg {
                s: root.s
                options: [
                    { label: "All day", value: "allday" },
                    { label: "Timed", value: "timed" }
                ]
                value: editor.mode
                onPicked: (v) => editor.mode = v
            }

            Row {
                width: parent.width
                spacing: 6 * root.s
                visible: editor.mode === "timed"

                Rectangle {
                    width: (parent.width - 6 * root.s) / 2
                    height: 26 * root.s
                    radius: Motion.rSmall * root.s
                    color: Theme.frameBg
                    border.width: startField.activeFocus ? 1.5 : 1
                    border.color: startField.activeFocus ? Qt.alpha(Theme.focusRing, 0.72) : Theme.hairSoft

                    TextField {
                        id: startField
                        anchors.fill: parent
                        anchors.leftMargin: 7 * root.s
                        anchors.rightMargin: 7 * root.s
                        background: null
                        padding: 0
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.primaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(11, root.s, 10)
                        font.features: { "tnum": 1 }
                        placeholderText: "09:00"
                        placeholderTextColor: Theme.mutedText
                        inputMethodHints: Qt.ImhPreferNumbers
                        selectByMouse: true
                        selectionColor: Theme.accentContainer
                        selectedTextColor: Theme.accentContainerInk
                        onTextChanged: editor.startVal = text
                        Keys.onReturnPressed: editor.commit()
                    }
                }

                Rectangle {
                    width: (parent.width - 6 * root.s) / 2
                    height: 26 * root.s
                    radius: Motion.rSmall * root.s
                    color: Theme.frameBg
                    border.width: endField.activeFocus ? 1.5 : 1
                    border.color: endField.activeFocus ? Qt.alpha(Theme.focusRing, 0.72) : Theme.hairSoft

                    TextField {
                        id: endField
                        anchors.fill: parent
                        anchors.leftMargin: 7 * root.s
                        anchors.rightMargin: 7 * root.s
                        background: null
                        padding: 0
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.primaryText
                        font.family: Theme.font
                        font.pixelSize: Theme.px(11, root.s, 10)
                        font.features: { "tnum": 1 }
                        placeholderText: "until"
                        placeholderTextColor: Theme.mutedText
                        inputMethodHints: Qt.ImhPreferNumbers
                        selectByMouse: true
                        selectionColor: Theme.accentContainer
                        selectedTextColor: Theme.accentContainerInk
                        onTextChanged: editor.endVal = text
                        Keys.onReturnPressed: editor.commit()
                    }
                }
            }

            SettingsSeg {
                s: root.s
                options: [
                    { label: "Once", value: "" },
                    { label: "Month", value: "month" },
                    { label: "Year", value: "year" }
                ]
                value: editor.recur
                onPicked: (v) => {
                    editor.recurManual = true;
                    editor.recur = v;
                    if (v !== "") {
                        root.selEndDate = "";
                        root.pickingEnd = false;
                    }
                }
            }

            Row {
                width: parent.width
                spacing: 6 * root.s
                visible: editor.recur === ""

                Rectangle {
                    id: spanChip
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - extendBtn.width - clearSpan.width - (clearSpan.visible ? 12 : 6) * root.s
                    height: 24 * root.s
                    radius: Motion.rSmall * root.s
                    color: Theme.frameBg
                    border.width: 1
                    border.color: Theme.hairSoft

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 7 * root.s
                        anchors.right: parent.right
                        anchors.rightMargin: 6 * root.s
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6 * root.s

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6 * root.s
                            height: 6 * root.s
                            radius: width / 2
                            color: Theme.onGlow
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, parent.width - 12 * root.s)
                            elide: Text.ElideRight
                            text: editor.spanLabel
                            textFormat: Text.PlainText
                            color: root.selEndDate.length > 0 ? Theme.primaryText : Theme.secondaryText
                            font.family: Theme.font
                            font.pixelSize: Theme.px(10, root.s, 9.5)
                            font.weight: Font.Medium
                            font.features: { "tnum": 1 }
                        }
                    }
                }

                ActionButton {
                    id: extendBtn
                    anchors.verticalCenter: parent.verticalCenter
                    s: root.s
                    compact: true
                    active: root.pickingEnd
                    text: root.pickingEnd ? "Pick…" : (root.selEndDate.length > 0 ? "Edit" : "+ Days")
                    variant: "secondary"
                    onClicked: {
                        if (root.pickingEnd) {
                            root.pickingEnd = false;
                            root.hoverDay = 0;
                        } else {
                            root.selEndDate = "";
                            root.pickingEnd = true;
                        }
                    }
                }

                Item {
                    id: clearSpan
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? 18 * root.s : 0
                    height: 18 * root.s
                    visible: root.selEndDate.length > 0 && !root.pickingEnd

                    GlyphIcon {
                        anchors.centerIn: parent
                        width: 14 * root.s
                        height: 14 * root.s
                        name: "close"
                        color: clearArea.containsMouse ? Theme.danger : Theme.iconDim
                        stroke: 1.7
                    }
                    MouseArea {
                        id: clearArea
                        anchors.fill: parent
                        anchors.margins: -4 * root.s
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selEndDate = ""
                    }
                }
            }
        }
    }
}
