import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// Popup Git (Mod+G / tombol Git di Tools): add, commit, push, pull dari island.
// Semua perintah git dijalankan bridge (git_ops.py); popup hanya mengirim aksi
// dan menampilkan GitState / GitResult / GitMessage.
PanelWindow {
    id: pop

    required property var host     // root HermesMochi
    required property var prefs    // JsonAdapter settings (gitRepo)

    readonly property var theme: host.theme
    property bool open: false
    property var repos: []
    property var state: null
    property bool busy: false
    property string busyText: ""
    property string result: ""
    property bool resultOk: true
    property string view: "files"          // files | repos | branches | pr
    property string prBase: ""
    property string prUrl: ""
    property string mergeConfirm: ""       // branch yang menunggu klik kedua (merge ke main/master)
    property bool pushConfirm: false

    readonly property string path: prefs.gitRepo
    readonly property var files: state && state.path === path ? state.files : []
    readonly property int stagedCount: files.filter(f => f.staged).length
    readonly property bool protectedBranch: !!state && (state.branch === "main" || state.branch === "master")
    readonly property var localBranches: state ? state.branches : []
    // Branch remote yang belum punya salinan lokal (bisa di-checkout langsung).
    readonly property var remoteOnly: state ? state.remote_branches.filter(b => state.branches.indexOf(b.substring(b.indexOf("/") + 1)) < 0) : []

    screen: host.screen
    visible: open
    anchors { top: true }
    margins { top: 64 }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qbot-git"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    color: "transparent"
    implicitWidth: 620
    implicitHeight: card.implicitHeight

    // ---- API untuk HermesMochi ----
    function show() {
        open = true;
        view = "files";
        result = "";
        host.sendQuietCommand({action: "git_repos"});
        if (path) refresh();
        message.forceActiveFocus();
    }
    function hide() { open = false; }
    function toggle() { if (open) hide(); else show(); }

    function send(action, extra, label) {
        if (!path) { report(false, "Pilih repo dulu"); return; }
        busy = true;
        busyText = label || "";
        let payload = Object.assign({action: action, path: path}, extra || {});
        host.sendQuietCommand(payload, msg => {
            // Hanya error validasi yang kembali di sini; hasil git datang lewat GitResult.
            if (!msg.ok) { pop.busy = false; pop.report(false, msg.message); }
        });
    }
    function refresh() { send("git_state", {}, "Memuat…"); }

    function report(ok, text) {
        resultOk = ok;
        result = text || "";
    }

    function openPr() {
        if (!state) return;
        let candidates = localBranches.filter(b => b !== state.branch);
        prBase = candidates.indexOf(state.default_branch) >= 0 ? state.default_branch : (candidates[0] || "");
        prTitle.text = state.last_subject || state.branch;
        prBody.text = "";
        view = "pr";
        prTitle.forceActiveFocus();
    }

    function createPr() {
        if (!prBase) { report(false, "Pilih base branch"); return; }
        if (!prTitle.text.trim()) { report(false, "Judul PR kosong"); prTitle.forceActiveFocus(); return; }
        prUrl = "";
        send("git_pr", {base: prBase, title: prTitle.text.trim(), body: prBody.text.trim()}, "Membuat PR…");
        view = "files";
    }

    function selectRepo(repoPath) {
        prefs.gitRepo = repoPath;
        state = null;
        prUrl = "";
        view = "files";
        refresh();
    }

    function toggleFile(file) { send("git_stage", {files: [file.path], staged: !file.staged}); }
    function stageAll(on) { send("git_stage", {files: "all", staged: on}); }

    function commit() {
        let text = message.text.trim();
        if (!text) { report(false, "Tulis pesan commit dulu"); message.forceActiveFocus(); return; }
        // Belum ada yang di-add: commit semua perubahan (seperti smart commit).
        send("git_commit", {message: text, all: stagedCount === 0}, "Commit…");
    }

    function push() {
        if (protectedBranch && !pushConfirm) {
            pushConfirm = true;
            confirmReset.restart();
            report(false, "Push langsung ke " + state.branch + "? Klik Push sekali lagi untuk yakin");
            return;
        }
        pushConfirm = false;
        send("git_push", {}, "Push…");
    }

    function handleEvent(msg) {
        switch (msg.event) {
        case "GitRepos":
            repos = msg.repos || [];
            // Repo tersimpan sudah dihapus/dipindah: pakai repo yang terakhir disentuh.
            if (repos.length && !repos.some(r => r.path === path)) selectRepo(repos[0].path);
            break;
        case "GitState":
            if (msg.path === path) { state = msg; busy = false; }
            break;
        case "GitResult":
            busy = false;
            report(msg.ok, msg.message);
            if (msg.ok && msg.action === "commit") message.text = "";
            if (msg.action === "pr" && msg.url) prUrl = msg.url;
            break;
        case "GitMessage":
            if (msg.reset) message.text = "";
            message.text += msg.text || "";
            break;
        }
    }

    function switchBranch(name) { send("git_switch", {branch: name}, "Pindah branch…"); view = "files"; }

    function createBranch() {
        let name = newBranch.text.trim();
        if (!name) { report(false, "Tulis nama branch baru"); newBranch.forceActiveFocus(); return; }
        send("git_switch", {branch: name, create: true}, "Membuat branch…");
        newBranch.text = "";
        view = "files";
    }

    function mergeBranch(name) {
        if (protectedBranch && mergeConfirm !== name) {
            mergeConfirm = name;
            confirmReset.restart();
            report(false, "Merge " + name + " langsung ke " + state.branch + "? Klik Merge sekali lagi untuk yakin");
            return;
        }
        mergeConfirm = "";
        send("git_merge", {branch: name}, "Merge…");
        view = "files";
    }

    Timer { id: confirmReset; interval: 8000; onTriggered: { pop.pushConfirm = false; pop.mergeConfirm = ""; } }

    component Chip: Rectangle {
        id: chip
        property string label: ""
        property bool accent: false
        property bool enabledChip: true
        signal clicked()
        implicitWidth: chipText.implicitWidth + 22
        implicitHeight: 28
        radius: 8
        opacity: enabledChip ? 1 : 0.45
        color: accent ? (chipHover.hovered ? Qt.lighter(pop.theme.accent, 1.1) : pop.theme.accent)
                      : (chipHover.hovered ? pop.theme.surface1 : pop.theme.surface0)
        border.width: 1
        border.color: accent ? "transparent" : pop.theme.surface1
        UiText {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            color: chip.accent ? pop.theme.base : pop.theme.text
            font.pixelSize: 12
            font.bold: true
        }
        HoverHandler { id: chipHover; cursorShape: chip.enabledChip ? Qt.PointingHandCursor : Qt.ArrowCursor }
        TapHandler { enabled: chip.enabledChip && !pop.busy; onTapped: chip.clicked() }
    }

    Rectangle {
        id: card
        width: parent.width
        implicitHeight: column.implicitHeight + 24
        radius: 16
        color: pop.theme.base
        border.width: 1
        border.color: pop.theme.surface1

        Keys.onEscapePressed: pop.hide()

        ColumnLayout {
            id: column
            x: 12
            y: 12
            width: parent.width - 24
            spacing: 10

            // ---- Header: repo · branch · ahead/behind ----
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Chip {
                    label: (pop.state ? pop.state.name : (pop.path ? pop.path.split("/").pop() : "Pilih repo")) + "  ▾"
                    onClicked: pop.view = pop.view === "repos" ? "files" : "repos"
                }
                Rectangle {
                    id: branchChip
                    visible: !!pop.state
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: pop.view = pop.view === "branches" ? "files" : "branches" }
                    implicitWidth: branchText.implicitWidth + 20
                    implicitHeight: 28
                    radius: 14
                    color: pop.protectedBranch ? Qt.rgba(0.96, 0.62, 0.04, 0.15) : pop.theme.surface0
                    border.width: 1
                    border.color: pop.protectedBranch ? "#f59e0b" : pop.theme.surface1
                    UiText {
                        id: branchText
                        anchors.centerIn: parent
                        text: pop.state ? "⎇ " + (pop.state.branch || "HEAD terlepas") + "  ▾" : ""
                        color: pop.protectedBranch ? "#f59e0b" : pop.theme.textDim
                        font.pixelSize: 12
                        font.bold: true
                    }
                }
                UiText {
                    visible: !!pop.state && (pop.state.ahead > 0 || pop.state.behind > 0)
                    text: pop.state ? (pop.state.ahead ? "↑" + pop.state.ahead + " " : "") + (pop.state.behind ? "↓" + pop.state.behind : "") : ""
                    color: pop.theme.subtext1
                    font.pixelSize: 12
                    font.bold: true
                }
                UiText {
                    visible: !!pop.state && !pop.state.upstream && !!pop.state.branch
                    text: "belum di-push"
                    color: pop.theme.subtext0
                    font.pixelSize: 11
                }
                Item { Layout.fillWidth: true }
                UiText {
                    visible: pop.busy
                    text: pop.busyText || "…"
                    color: pop.theme.subtext0
                    font.pixelSize: 11
                }
                Chip { label: "⟳"; onClicked: pop.refresh() }
                Chip { label: "✕"; onClicked: pop.hide() }
            }

            // ---- Pilih repo ----
            ListView {
                id: repoList
                visible: pop.view === "repos"
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(contentHeight, 7 * 32)
                clip: true
                spacing: 2
                model: pop.repos
                delegate: Rectangle {
                    required property var modelData
                    width: repoList.width
                    height: 30
                    radius: 8
                    color: modelData.path === pop.path ? pop.theme.surface0 : (repoHover.hovered ? pop.theme.mantle : "transparent")
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        UiText { text: modelData.name; color: pop.theme.text; font.pixelSize: 12; font.bold: true }
                        UiText {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            text: modelData.path.replace(/^\/home\/[^/]+/, "~")
                            color: pop.theme.subtext0
                            font.pixelSize: 10
                            elide: Text.ElideLeft
                        }
                    }
                    HoverHandler { id: repoHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: pop.selectRepo(modelData.path) }
                }
            }

            // ---- Branch: pindah, buat baru, merge ke branch aktif ----
            ColumnLayout {
                visible: pop.view === "branches"
                Layout.fillWidth: true
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 30
                        radius: 8
                        color: pop.theme.mantle
                        border.width: 1
                        border.color: newBranch.activeFocus ? pop.theme.surface2 : pop.theme.surface1
                        TextField {
                            id: newBranch
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            renderType: Text.NativeRendering
                            font.family: "Roboto"
                            font.pixelSize: 12
                            placeholderText: "Nama branch baru, mis. fitur/login"
                            placeholderTextColor: pop.theme.subtext0
                            color: pop.theme.text
                            background: null
                            verticalAlignment: TextInput.AlignVCenter
                            leftPadding: 0; rightPadding: 0
                            Keys.onReturnPressed: pop.createBranch()
                            Keys.onEnterPressed: pop.createBranch()
                            Keys.onEscapePressed: pop.view = "files"
                        }
                    }
                    Chip { label: "Buat & pindah"; accent: true; onClicked: pop.createBranch() }
                }

                ListView {
                    id: branchList
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(contentHeight, 8 * 32)
                    clip: true
                    spacing: 2
                    model: pop.localBranches.concat(pop.remoteOnly)
                    delegate: Rectangle {
                        id: branchRow
                        required property var modelData
                        readonly property bool current: !!pop.state && modelData === pop.state.branch
                        readonly property bool remote: pop.localBranches.indexOf(modelData) < 0
                        width: branchList.width
                        height: 30
                        radius: 8
                        color: current ? pop.theme.surface0 : (branchHover.hovered ? pop.theme.mantle : "transparent")
                        HoverHandler { id: branchHover }
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 4
                            spacing: 6
                            UiText {
                                text: branchRow.current ? "●" : (branchRow.remote ? "☁" : "⎇")
                                color: branchRow.current ? "#22c55e" : pop.theme.subtext0
                                font.pixelSize: 11
                            }
                            UiText {
                                Layout.fillWidth: true
                                text: branchRow.modelData + (branchRow.current ? "  (aktif)" : "")
                                color: branchRow.current ? pop.theme.text : pop.theme.textDim
                                font.pixelSize: 12
                                font.bold: branchRow.current
                                elide: Text.ElideMiddle
                            }
                            Chip {
                                visible: !branchRow.current && branchHover.hovered
                                implicitHeight: 24
                                label: "Pindah"
                                onClicked: pop.switchBranch(branchRow.modelData)
                            }
                            Chip {
                                visible: !branchRow.current && !!pop.state && !!pop.state.branch
                                         && (branchHover.hovered || pop.mergeConfirm === branchRow.modelData)
                                implicitHeight: 24
                                label: pop.mergeConfirm === branchRow.modelData ? "Yakin merge?" : "Merge ke " + pop.state.branch
                                onClicked: pop.mergeBranch(branchRow.modelData)
                            }
                        }
                    }
                }
            }

            // ---- Pull request (gh) ----
            ColumnLayout {
                visible: pop.view === "pr"
                Layout.fillWidth: true
                spacing: 8

                UiText {
                    text: "PULL REQUEST · " + (pop.state ? pop.state.branch : "") + " → " + (pop.prBase || "?")
                    color: pop.theme.subtext0
                    font.pixelSize: 11
                    font.bold: true
                }
                UiText {
                    visible: !!pop.state && pop.protectedBranch
                    Layout.fillWidth: true
                    text: "Kamu sedang di " + (pop.state ? pop.state.branch : "") + ". Buat branch fitur dulu (klik chip branch) lalu commit di sana."
                    color: "#f59e0b"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    UiText { text: "Base:"; color: pop.theme.subtext1; font.pixelSize: 12; height: 26; verticalAlignment: Text.AlignVCenter }
                    Repeater {
                        model: pop.state ? pop.localBranches.filter(b => b !== pop.state.branch) : []
                        Chip {
                            required property var modelData
                            implicitHeight: 26
                            label: modelData
                            accent: modelData === pop.prBase
                            onClicked: pop.prBase = modelData
                        }
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 32
                    radius: 8
                    color: pop.theme.mantle
                    border.width: 1
                    border.color: prTitle.activeFocus ? pop.theme.surface2 : pop.theme.surface1
                    TextField {
                        id: prTitle
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        renderType: Text.NativeRendering
                        font.family: "Roboto"
                        font.pixelSize: 13
                        placeholderText: "Judul PR"
                        placeholderTextColor: pop.theme.subtext0
                        color: pop.theme.text
                        background: null
                        verticalAlignment: TextInput.AlignVCenter
                        leftPadding: 0; rightPadding: 0
                        Keys.onReturnPressed: pop.createPr()
                        Keys.onEnterPressed: pop.createPr()
                        Keys.onEscapePressed: pop.view = "files"
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 64
                    radius: 8
                    color: pop.theme.mantle
                    border.width: 1
                    border.color: prBody.activeFocus ? pop.theme.surface2 : pop.theme.surface1
                    TextArea {
                        id: prBody
                        anchors.fill: parent
                        anchors.margins: 2
                        renderType: Text.NativeRendering
                        font.family: "Roboto"
                        font.pixelSize: 12
                        wrapMode: TextEdit.Wrap
                        placeholderText: "Deskripsi (opsional)"
                        placeholderTextColor: pop.theme.subtext0
                        color: pop.theme.text
                        background: null
                        Keys.onEscapePressed: pop.view = "files"
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    UiText {
                        Layout.fillWidth: true
                        text: pop.state && (!pop.state.upstream || pop.state.ahead) ? "Branch akan di-push dulu otomatis." : ""
                        color: pop.theme.subtext0
                        font.pixelSize: 11
                    }
                    Chip { label: "Batal"; onClicked: pop.view = "files" }
                    Chip {
                        label: "Buat PR"
                        accent: true
                        enabledChip: !!pop.prBase && !pop.protectedBranch
                        onClicked: pop.createPr()
                    }
                }
            }

            // ---- Perubahan ----
            ColumnLayout {
                visible: pop.view === "files"
                Layout.fillWidth: true
                spacing: 4

                // Merge berhenti karena konflik: selesaikan file lalu commit, atau batalkan.
                Rectangle {
                    visible: !!pop.state && pop.state.merging
                    Layout.fillWidth: true
                    implicitHeight: 36
                    radius: 8
                    color: Qt.rgba(0.97, 0.44, 0.44, 0.12)
                    border.width: 1
                    border.color: "#f87171"
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 4
                        UiText {
                            Layout.fillWidth: true
                            text: "Merge berhenti karena konflik. Perbaiki file merah, add, lalu commit."
                            color: "#fca5a5"
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                        Chip { implicitHeight: 26; label: "Batalkan merge"; onClicked: pop.send("git_merge_abort", {}, "Membatalkan…") }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    UiText {
                        text: pop.state && pop.state.merging ? "MERGE BELUM SELESAI" : "PERUBAHAN (" + pop.files.length + ")"
                        color: pop.state && pop.state.merging ? "#f87171" : pop.theme.subtext0
                        font.pixelSize: 11
                        font.bold: true
                    }
                    Item { Layout.fillWidth: true }
                    UiText {
                        visible: pop.files.length > 0
                        text: pop.stagedCount === pop.files.length ? "Unstage semua" : "Add semua"
                        color: pop.theme.accent
                        font.pixelSize: 11
                        font.bold: true
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                        TapHandler { enabled: !pop.busy; onTapped: pop.stageAll(pop.stagedCount !== pop.files.length) }
                    }
                }

                UiText {
                    visible: pop.files.length === 0
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    Layout.bottomMargin: 6
                    horizontalAlignment: Text.AlignHCenter
                    text: !pop.path ? "Pilih repo di kiri atas" : !pop.state ? "Memuat…" : "Tidak ada perubahan · " + (pop.state.last_subject || "")
                    color: pop.theme.subtext0
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }

                ListView {
                    id: fileList
                    visible: pop.files.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(contentHeight, 8 * 28)
                    clip: true
                    spacing: 1
                    model: pop.files
                    delegate: Rectangle {
                        id: fileRow
                        required property var modelData
                        width: fileList.width
                        height: 27
                        radius: 6
                        color: fileHover.hovered ? pop.theme.mantle : "transparent"
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 8
                            Rectangle {
                                width: 15; height: 15; radius: 4
                                color: fileRow.modelData.staged ? pop.theme.accent : "transparent"
                                border.width: 1.5
                                border.color: fileRow.modelData.staged ? pop.theme.accent : pop.theme.surface2
                                UiText {
                                    anchors.centerIn: parent
                                    visible: fileRow.modelData.staged
                                    text: "✓"
                                    color: pop.theme.base
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }
                            UiText {
                                Layout.preferredWidth: 52
                                text: fileRow.modelData.kind
                                color: fileRow.modelData.conflict ? "#f87171"
                                     : fileRow.modelData.kind === "baru" ? "#22c55e"
                                     : fileRow.modelData.kind === "hapus" ? "#f87171" : "#f59e0b"
                                font.pixelSize: 10
                                font.bold: true
                            }
                            UiText {
                                Layout.fillWidth: true
                                text: fileRow.modelData.path
                                color: fileRow.modelData.staged ? pop.theme.text : pop.theme.textDim
                                font.pixelSize: 12
                                elide: Text.ElideMiddle
                            }
                        }
                        HoverHandler { id: fileHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { enabled: !pop.busy; onTapped: pop.toggleFile(fileRow.modelData) }
                    }
                }

                // Pesan commit
                Rectangle {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    implicitHeight: Math.max(40, Math.min(110, message.contentHeight + 18))
                    radius: 10
                    color: pop.theme.mantle
                    border.width: 1
                    border.color: message.activeFocus ? pop.theme.surface2 : pop.theme.surface1
                    TextArea {
                        id: message
                        anchors.fill: parent
                        anchors.margins: 2
                        renderType: Text.NativeRendering
                        font.family: "Roboto"
                        font.pixelSize: 13
                        wrapMode: TextEdit.Wrap
                        placeholderText: pop.stagedCount === 0 && pop.files.length
                                         ? "Pesan commit… (belum ada yang di-add: semua file ikut)"
                                         : "Pesan commit…  (Ctrl+Enter untuk commit)"
                        placeholderTextColor: pop.theme.subtext0
                        color: pop.theme.text
                        background: null
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Escape) {
                                pop.hide();
                                event.accepted = true;
                            } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                       && (event.modifiers & Qt.ControlModifier)) {
                                pop.commit();
                                event.accepted = true;
                            }
                        }
                    }
                }
            }

            // ---- Aksi ----
            RowLayout {
                id: actionRow
                Layout.fillWidth: true
                spacing: 6
                Chip {
                    label: "✨ Buat pesan"
                    enabledChip: pop.files.length > 0
                    onClicked: pop.send("git_suggest", {}, "Menulis pesan…")
                }
                Chip {
                    label: pop.stagedCount ? "Commit " + pop.stagedCount + " file" : "Commit semua"
                    accent: true
                    enabledChip: pop.files.length > 0
                    onClicked: pop.commit()
                }
                Item { Layout.fillWidth: true }
                Chip {
                    visible: !!pop.state && pop.state.github
                    label: "PR"
                    onClicked: pop.view === "pr" ? pop.view = "files" : pop.openPr()
                }
                Chip {
                    label: "Pull" + (pop.state && pop.state.behind ? " ↓" + pop.state.behind : "")
                    enabledChip: !!pop.state && !!pop.state.upstream
                    onClicked: pop.send("git_pull", {}, "Pull…")
                }
                Chip {
                    label: (pop.pushConfirm ? "Yakin push?" : "Push") + (pop.state && pop.state.ahead ? " ↑" + pop.state.ahead : "")
                    enabledChip: !!pop.state && pop.state.has_remote && !!pop.state.branch
                    onClicked: pop.push()
                }
            }

            RowLayout {
                visible: pop.prUrl !== ""
                Layout.fillWidth: true
                spacing: 8
                UiText {
                    Layout.fillWidth: true
                    text: pop.prUrl
                    color: pop.theme.accent
                    font.pixelSize: 12
                    elide: Text.ElideMiddle
                }
                Chip { implicitHeight: 26; label: "Buka PR"; onClicked: Qt.openUrlExternally(pop.prUrl) }
                Chip { implicitHeight: 26; label: "Salin"; onClicked: Quickshell.execDetached(["wl-copy", "--", pop.prUrl]) }
            }

            UiText {
                visible: pop.result !== ""
                Layout.fillWidth: true
                text: pop.result
                color: pop.resultOk ? "#22c55e" : "#f87171"
                font.pixelSize: 12
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
            }
        }
    }
}
