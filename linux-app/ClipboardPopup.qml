import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// Riwayat clipboard (Mod+Alt+V): cari, lalu Enter untuk menempel ke jendela asal.
// Data dari cliphist lewat bridge (clipboard_history.py); popup hanya menampilkan.
PanelWindow {
    id: pop

    required property var host     // root HermesMochi: theme, sendQuietCommand

    readonly property var theme: host.theme
    property bool open: false
    property var items: []
    property int current: 0
    property string error: ""
    property bool loaded: false

    screen: host.screen
    visible: open
    anchors { top: true }
    margins { top: 70 }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qbot-clipboard"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    color: "transparent"
    implicitWidth: 560
    implicitHeight: card.implicitHeight

    function show() {
        search.text = "";
        items = [];
        current = 0;
        error = "";
        loaded = false;
        open = true;
        refresh();
        search.forceActiveFocus();
    }

    function hide() { open = false; }
    function toggle() { if (open) hide(); else show(); }

    function refresh() {
        host.sendQuietCommand({action: "clip_list", query: search.text}, msg => {
            if (!msg.ok) pop.error = msg.message || "cliphist tidak tersedia";
        });
    }

    function handleEvent(msg) {
        if (msg.query !== search.text) return;   // hasil pencarian lama
        items = msg.items || [];
        current = Math.min(current, Math.max(0, items.length - 1));
        error = "";
        loaded = true;
    }

    function choose(index, paste) {
        let item = items[index];
        if (!item) return;
        hide();   // tutup dulu: fokus kembali ke jendela asal sebelum paste ditekan
        host.sendQuietCommand({action: "clip_paste", entry: item.id, paste: paste}, msg => {
            host.showActionToast(!!msg.ok, msg.ok ? (paste ? "Ditempel dari riwayat" : "Tersalin ke clipboard") : msg.message);
        });
    }

    function remove(index) {
        let item = items[index];
        if (!item) return;
        items = items.filter((_, i) => i !== index);
        current = Math.min(current, Math.max(0, items.length - 1));
        host.sendQuietCommand({action: "clip_delete", entry: item.id}, msg => { if (!msg.ok) pop.refresh(); });
    }

    Timer {
        id: searchDebounce
        interval: 140
        onTriggered: pop.refresh()
    }

    Rectangle {
        id: card
        width: parent.width
        implicitHeight: column.implicitHeight + 24
        radius: 16
        color: pop.theme.base
        border.width: 1
        border.color: pop.theme.surface1

        ColumnLayout {
            id: column
            x: 12
            y: 12
            width: parent.width - 24
            spacing: 8

            // Kolom cari
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 36
                radius: 10
                color: pop.theme.mantle
                border.width: 1
                border.color: search.activeFocus ? pop.theme.surface2 : pop.theme.surface1

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 8
                    UiText {
                        text: "⌕"
                        color: pop.theme.subtext0
                        font.pixelSize: 15
                    }
                    TextField {
                        id: search
                        Layout.fillWidth: true
                        renderType: Text.NativeRendering
                        font.family: "Roboto"
                        font.pixelSize: 13
                        placeholderText: "Cari riwayat clipboard…"
                        placeholderTextColor: pop.theme.subtext0
                        color: pop.theme.text
                        background: null
                        leftPadding: 0; rightPadding: 0; topPadding: 2; bottomPadding: 2
                        onTextChanged: { pop.current = 0; searchDebounce.restart(); }
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Escape) {
                                pop.hide();
                            } else if (event.key === Qt.Key_Down) {
                                pop.current = Math.min(pop.current + 1, pop.items.length - 1);
                            } else if (event.key === Qt.Key_Up) {
                                pop.current = Math.max(pop.current - 1, 0);
                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                pop.choose(pop.current, !(event.modifiers & Qt.ShiftModifier));
                            } else if (event.key === Qt.Key_Delete) {
                                pop.remove(pop.current);
                            } else {
                                return;
                            }
                            event.accepted = true;
                        }
                    }
                    UiText {
                        text: pop.items.length ? pop.items.length + " entri" : ""
                        color: pop.theme.subtext0
                        font.pixelSize: 10
                    }
                }
            }

            UiText {
                visible: pop.items.length === 0
                Layout.fillWidth: true
                Layout.topMargin: 6
                Layout.bottomMargin: 6
                horizontalAlignment: Text.AlignHCenter
                text: pop.error ? pop.error : !pop.loaded ? "Memuat…"
                    : search.text ? "Tidak ada yang cocok" : "Riwayat clipboard kosong"
                color: pop.error ? "#f87171" : pop.theme.subtext0
                font.pixelSize: 12
            }

            ListView {
                id: list
                visible: pop.items.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(contentHeight, 8 * 40)
                clip: true
                spacing: 2
                model: pop.items
                currentIndex: pop.current
                highlightMoveDuration: 0
                onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool selected: index === pop.current
                    width: list.width
                    height: 38
                    radius: 8
                    color: selected ? pop.theme.surface0 : (rowHover.hovered ? pop.theme.mantle : "transparent")

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 8
                        spacing: 8
                        UiText {
                            Layout.preferredWidth: 18
                            text: row.index < 9 ? String(row.index + 1) : ""
                            color: pop.theme.overlay
                            font.pixelSize: 10
                        }
                        UiText {
                            Layout.fillWidth: true
                            // Satu baris: baris baru dan tab ditampilkan sebagai spasi.
                            text: row.modelData.text.replace(/\s+/g, " ").trim()
                            color: row.selected ? pop.theme.text : pop.theme.textDim
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                        UiText {
                            visible: row.selected
                            text: "Enter"
                            color: pop.theme.subtext0
                            font.pixelSize: 10
                        }
                    }

                    HoverHandler { id: rowHover }
                    TapHandler {
                        onTapped: pop.choose(row.index, true)
                    }
                }
            }

            UiText {
                Layout.fillWidth: true
                text: "Enter tempel · Shift+Enter salin saja · Del hapus · Esc tutup"
                color: pop.theme.overlay
                font.pixelSize: 10
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }
}
