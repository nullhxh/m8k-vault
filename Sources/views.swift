import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers

struct spinner_view: View {
    @State private var turning = false
    var body: some View {
        Text(glyph.spin)
            .font(_00013_icon(16))
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}

func _00300_label(_ text: String) -> some View {
    Text(text)
        .font(_00012_mono_bold(11))
        .tracking(2)
        .foregroundStyle(palette.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
}

func _00301_chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(label)
            .font(_00012_mono_bold(12))
            .tracking(2)
            .foregroundStyle(selected ? palette.bg : palette.gold)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(selected ? palette.gold : palette.card)
            .overlay(Rectangle().stroke(selected ? palette.gold : palette.line, lineWidth: 2))
    }
    .buttonStyle(.plain)
}

func _00302_outline(_ icon: String, _ label: String) -> some View {
    HStack(spacing: 8) {
        Text(icon).font(_00013_icon(14))
        Text(label).font(_00012_mono_bold(12)).tracking(1)
    }
    .foregroundStyle(palette.gold)
    .frame(maxWidth: .infinity)
    .frame(height: 48)
    .background(palette.card)
    .overlay(Rectangle().stroke(palette.gold, lineWidth: 2))
}

func _00303_primary(_ icon: String, _ label: String, busy: Bool) -> some View {
    HStack(spacing: 12) {
        if busy {
            spinner_view()
        } else {
            Text(icon).font(_00013_icon(16))
        }
        Text(label)
            .font(_00012_mono_bold(16))
            .tracking(2)
    }
    .foregroundStyle(palette.bg)
    .frame(maxWidth: .infinity)
    .frame(height: 56)
    .background(busy ? palette.gold_dim : palette.gold)
}

func _00304_hint(_ text: String) -> some View {
    Text(text)
        .font(_00011_mono(12))
        .foregroundStyle(palette.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.card)
        .overlay(Rectangle().stroke(palette.line, lineWidth: 2))
}

struct field_view: View {
    let label: String
    @Binding var text: String
    var secret = false
    var placeholder = ""

    var body: some View {
        VStack(spacing: 8) {
            _00300_label(label)
            Group {
                if secret {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(palette.line))
                } else {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundColor(palette.line))
                }
            }
            .font(_00011_mono(14))
            .foregroundStyle(palette.text)
            .tint(palette.gold)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(palette.card)
            .overlay(Rectangle().stroke(palette.line, lineWidth: 2))
        }
    }
}

func _00305_size(_ bytes: Int64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(bytes)
    var unit = 0
    while value >= 1024 && unit < units.count - 1 {
        value /= 1024
        unit += 1
    }
    return unit == 0 ? "\(bytes) B" : String(format: "%.1f %@", value, units[unit])
}

enum home_mode {
    case list
    case create
    case add
    case unlock
}

enum picker_mode {
    case create_parent
    case add_folder
}

struct root_view: View {
    @StateObject private var model = vault_model()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            if model.session != nil {
                browser_view(model: model)
            } else {
                home_view(model: model)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: phase) { value in
            if value == .background { model._00221_lock() }
        }
    }
}

struct banner_view: View {
    let note: banner

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(note.ok ? glyph.check : glyph.warn)
                .font(_00013_icon(14))
                .foregroundStyle(note.ok ? palette.gold : palette.red)
                .frame(width: 16)
            Text(note.text)
                .font(_00011_mono(12))
                .foregroundStyle(palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(palette.card)
        .overlay(Rectangle().stroke(note.ok ? palette.line : palette.red, lineWidth: 2))
    }
}

struct home_view: View {
    @ObservedObject var model: vault_model
    @State private var mode = home_mode.list
    @State private var kind = vault_kind.app
    @State private var name = ""
    @State private var password = ""
    @State private var repeat_password = ""
    @State private var server_url = ""
    @State private var server_user = ""
    @State private var server_password = ""
    @State private var chosen: vault_record?
    @State private var picking = false
    @State private var picker = picker_mode.add_folder
    @State private var forgetting: vault_record?

    var body: some View {
        VStack(spacing: 16) {
            _00310_header()
            ScrollView {
                VStack(spacing: 16) {
                    if let note = model.note { banner_view(note: note) }
                    switch mode {
                    case .list: _00311_list()
                    case .create: _00312_create()
                    case .add: _00313_add()
                    case .unlock: _00314_unlock()
                    }
                }
                .padding(2)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            if picker == .create_parent {
                let wanted = name.trimmingCharacters(in: .whitespaces)
                let pass = password
                Task {
                    await model._00211_create_in_folder(url, name: wanted, password: pass)
                    _00316_reset()
                }
            } else {
                model._00212_add_folder(url)
                if model.note?.ok == true { _00316_reset() }
            }
        }
        .confirmationDialog("remove vault", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting) { record in
            if record.kind == .app {
                Button("Delete vault and all its files", role: .destructive) { model._00214_forget(record, erase: true) }
            } else {
                Button("Remove from list (files stay)", role: .destructive) { model._00214_forget(record, erase: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { record in
            Text(record.kind == .app ? "\(record.name) lives only inside this app. Deleting it erases it for good."
                                     : "\(record.name) stays where it is. You can add it again later.")
        }
    }

    func _00310_header() -> some View {
        VStack(spacing: 8) {
            Text(glyph.vault)
                .font(_00013_icon(28))
                .foregroundStyle(palette.gold)
            Text("m8k Vault")
                .font(_00012_mono_bold(24))
                .tracking(4)
                .foregroundStyle(palette.gold)
            Text("gocryptfs vaults, your keys")
                .font(_00011_mono(12))
                .foregroundStyle(palette.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    func _00311_list() -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                Button { _00316_reset(); mode = .create } label: { _00302_outline(glyph.plus, "NEW VAULT") }
                    .buttonStyle(.plain)
                Button { _00316_reset(); mode = .add } label: { _00302_outline(glyph.folder_open, "ADD EXISTING") }
                    .buttonStyle(.plain)
            }
            if model.records.isEmpty {
                _00304_hint("no vaults yet. make a new one, or add a folder made with gocryptfs -init.")
            }
            ForEach(model.records) { record in
                Button {
                    chosen = record
                    password = ""
                    model.note = nil
                    mode = .unlock
                } label: {
                    HStack(spacing: 12) {
                        Text(record.icon)
                            .font(_00013_icon(16))
                            .foregroundStyle(palette.gold)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.name)
                                .font(_00012_mono_bold(14))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                            Text(record.place)
                                .font(_00011_mono(11))
                                .foregroundStyle(palette.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(glyph.lock)
                            .font(_00013_icon(14))
                            .foregroundStyle(palette.gold_dim)
                    }
                    .padding(16)
                    .background(palette.card)
                    .overlay(Rectangle().stroke(palette.line, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) { forgetting = record } label: {
                        Label(record.kind == .app ? "Delete vault" : "Remove from list", systemImage: "trash")
                    }
                }
            }
        }
    }

    func _00312_create() -> some View {
        let clean = name.trimmingCharacters(in: .whitespaces)
        let ready = !clean.isEmpty && !clean.contains("/") && password.count >= 8 && password == repeat_password
            && (kind != .server || URL(string: server_url)?.scheme?.hasPrefix("http") == true)
        return VStack(spacing: 16) {
            _00300_label("WHERE")
            HStack(spacing: 8) {
                _00301_chip("IN APP", selected: kind == .app) { kind = .app }
                _00301_chip("FILES", selected: kind == .files) { kind = .files }
                _00301_chip("SERVER", selected: kind == .server) { kind = .server }
            }
            _00304_hint(_00315_where_hint())
            field_view(label: "NAME", text: $name, placeholder: "photos")
            if kind == .server { _00317_server_fields() }
            field_view(label: "VAULT PASSWORD", text: $password, secret: true, placeholder: "8 characters or more")
            field_view(label: "REPEAT", text: $repeat_password, secret: true)
            if !repeat_password.isEmpty && password != repeat_password {
                Text("passwords do not match")
                    .font(_00011_mono(12))
                    .foregroundStyle(palette.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            _00304_hint("there is no reset. if you forget this password the files are gone.")
            Button {
                if kind == .files {
                    picker = .create_parent
                    picking = true
                } else {
                    var record = vault_record(name: clean, kind: kind)
                    if kind == .server {
                        record.url = server_url.trimmingCharacters(in: .whitespaces)
                        record.user = server_user
                    }
                    let pass = password
                    let dav_pass = server_password
                    Task {
                        await model._00210_create(record, password: pass, server_password: dav_pass)
                        if model.session != nil { _00316_reset() }
                    }
                }
            } label: {
                _00303_primary(glyph.key, model.busy ? "MAKING KEYS" : (kind == .files ? "PICK FOLDER" : "CREATE"), busy: model.busy)
            }
            .buttonStyle(.plain)
            .disabled(!ready || model.busy)
            .opacity(ready ? 1 : 0.5)
            Button { _00316_reset() } label: { _00302_outline(glyph.back, "CANCEL") }
                .buttonStyle(.plain)
        }
    }

    func _00313_add() -> some View {
        VStack(spacing: 16) {
            _00300_label("WHERE")
            HStack(spacing: 8) {
                _00301_chip("FILES", selected: kind != .server) { kind = .files }
                _00301_chip("SERVER", selected: kind == .server) { kind = .server }
            }
            if kind == .server {
                field_view(label: "NAME", text: $name, placeholder: "photos")
                _00317_server_fields()
                _00304_hint("address of the vault folder itself, the one holding gocryptfs.conf.")
                Button {
                    let record_name = name.trimmingCharacters(in: .whitespaces)
                    let url = server_url.trimmingCharacters(in: .whitespaces)
                    let user = server_user
                    let pass = server_password
                    Task {
                        await model._00213_add_server(name: record_name.isEmpty ? (URL(string: url)?.lastPathComponent ?? "vault") : record_name,
                                                      url: url, user: user, password: pass)
                        if model.note?.ok == true { _00316_reset() }
                    }
                } label: {
                    _00303_primary(glyph.server, model.busy ? "CHECKING" : "ADD", busy: model.busy)
                }
                .buttonStyle(.plain)
                .disabled(URL(string: server_url)?.scheme?.hasPrefix("http") != true || model.busy)
            } else {
                _00304_hint("pick the vault folder itself, the one holding gocryptfs.conf. icloud drive, on my iphone or any files provider works.")
                Button {
                    picker = .add_folder
                    picking = true
                } label: {
                    _00303_primary(glyph.folder_open, "PICK FOLDER", busy: false)
                }
                .buttonStyle(.plain)
            }
            Button { _00316_reset() } label: { _00302_outline(glyph.back, "CANCEL") }
                .buttonStyle(.plain)
        }
    }

    func _00314_unlock() -> some View {
        VStack(spacing: 16) {
            if let record = chosen {
                HStack(spacing: 12) {
                    Text(record.icon).font(_00013_icon(16)).foregroundStyle(palette.gold).frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.name).font(_00012_mono_bold(14)).foregroundStyle(palette.text)
                        Text(record.place).font(_00011_mono(11)).foregroundStyle(palette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(palette.card)
                .overlay(Rectangle().stroke(palette.gold, lineWidth: 2))
                field_view(label: "PASSWORD", text: $password, secret: true)
                    .onSubmit { _00318_unlock(record) }
                Button { _00318_unlock(record) } label: {
                    _00303_primary(glyph.unlock, model.busy ? "UNLOCKING" : "UNLOCK", busy: model.busy)
                }
                .buttonStyle(.plain)
                .disabled(password.isEmpty || model.busy)
            }
            Button { _00316_reset() } label: { _00302_outline(glyph.back, "BACK") }
                .buttonStyle(.plain)
        }
    }

    func _00315_where_hint() -> String {
        switch kind {
        case .app: return "kept inside this app. also shows in files > on my iphone > m8k Vault."
        case .files: return "you pick a folder in files (icloud drive, on my iphone...). the vault goes in a new folder with this name."
        case .server: return "webdav address of the new vault folder, e.g. http://m8k-vps:8080/vaults/photos"
        }
    }

    func _00316_reset() {
        mode = .list
        name = ""
        password = ""
        repeat_password = ""
        server_url = ""
        server_user = ""
        server_password = ""
        chosen = nil
        kind = .app
    }

    func _00317_server_fields() -> some View {
        VStack(spacing: 16) {
            field_view(label: "WEBDAV ADDRESS", text: $server_url, placeholder: "http://m8k-vps:8080/vaults/photos")
                .keyboardType(.URL)
            field_view(label: "SERVER USER", text: $server_user)
            field_view(label: "SERVER PASSWORD", text: $server_password, secret: true)
        }
    }

    func _00318_unlock(_ record: vault_record) {
        let pass = password
        Task {
            if await model._00215_unlock(record, password: pass) {
                password = ""
                mode = .list
                chosen = nil
            }
        }
    }
}

struct browser_view: View {
    @ObservedObject var model: vault_model
    @State private var picking = false
    @State private var photo_items: [PhotosPickerItem] = []
    @State private var naming = false
    @State private var new_name = ""
    @State private var renaming: vault_entry?
    @State private var deleting: vault_entry?
    @State private var preview: URL?
    @State private var sharing: URL?

    var body: some View {
        VStack(spacing: 16) {
            _00320_top()
            if let note = model.note {
                banner_view(note: note)
                    .onTapGesture { model.note = nil }
            }
            ScrollView {
                VStack(spacing: 8) {
                    if model.entries.isEmpty {
                        Text(model.busy ? "" : "empty folder")
                            .font(_00011_mono(12))
                            .foregroundStyle(palette.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    }
                    ForEach(model.entries) { entry in
                        _00321_row(entry)
                    }
                }
                .padding(2)
            }
            .refreshable { await model._00230_refresh() }
            if let stage = model.stage {
                HStack(spacing: 8) {
                    spinner_view().foregroundStyle(palette.gold)
                    Text(stage).font(_00011_mono(12)).foregroundStyle(palette.muted)
                }
                .frame(height: 24)
            }
            _00322_actions()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): Task { await model._00240_import(urls) }
            case .failure(let error): model._00203_fail(error)
            }
        }
        .onChange(of: photo_items) { items in
            guard !items.isEmpty else { return }
            photo_items = []
            Task { await model._00242_import_photos(items) }
        }
        .alert("new folder", isPresented: $naming) {
            TextField("name", text: $new_name)
            Button("Create") {
                let wanted = new_name
                if !wanted.trimmingCharacters(in: .whitespaces).isEmpty { Task { await model._00243_new_folder(wanted) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { entry in
            TextField("name", text: $new_name)
            Button("Rename") {
                let wanted = new_name
                if !wanted.trimmingCharacters(in: .whitespaces).isEmpty { Task { await model._00244_rename(entry, wanted) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("delete", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { entry in
            Button(entry.is_dir ? "Delete folder and everything in it" : "Delete \(entry.name)", role: .destructive) {
                Task { await model._00245_delete(entry) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { _00325_drop(preview); preview = nil } })) {
            if let preview { preview_view(url: preview).ignoresSafeArea() }
        }
        .sheet(isPresented: Binding(get: { sharing != nil }, set: { if !$0 { sharing = nil } })) {
            if let sharing { share_view(url: sharing) }
        }
    }

    func _00320_top() -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    if model.path.isEmpty { model._00221_lock() } else { model._00232_back() }
                } label: {
                    Text(model.path.isEmpty ? glyph.lock : glyph.back)
                        .font(_00013_icon(16))
                        .foregroundStyle(palette.gold)
                        .frame(width: 40, height: 40)
                        .background(palette.card)
                        .overlay(Rectangle().stroke(palette.line, lineWidth: 2))
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 2) {
                    Text((model.open_record?.name ?? "VAULT").uppercased())
                        .font(_00012_mono_bold(16))
                        .tracking(2)
                        .foregroundStyle(palette.gold)
                        .lineLimit(1)
                    Text("/" + model.path.map(\.name).joined(separator: "/"))
                        .font(_00011_mono(11))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 0)
                Button { model._00221_lock() } label: {
                    HStack(spacing: 6) {
                        Text(glyph.lock).font(_00013_icon(12))
                        Text("LOCK").font(_00012_mono_bold(11)).tracking(2)
                    }
                    .foregroundStyle(palette.bg)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(palette.gold)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 8)
    }

    func _00321_row(_ entry: vault_entry) -> some View {
        Button {
            if entry.is_dir {
                model._00231_enter(entry)
            } else {
                Task { if let url = await model._00246_decrypt(entry) { preview = url } }
            }
        } label: {
            HStack(spacing: 12) {
                Text(entry.is_dir ? glyph.folder : glyph.file)
                    .font(_00013_icon(16))
                    .foregroundStyle(entry.is_dir ? palette.gold : palette.gold_dim)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name)
                        .font(_00012_mono_bold(13))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !entry.is_dir {
                        Text(_00305_size(entry.size))
                            .font(_00011_mono(11))
                            .foregroundStyle(palette.muted)
                    }
                }
                Spacer(minLength: 0)
                if entry.is_dir {
                    Text(glyph.right).font(_00013_icon(12)).foregroundStyle(palette.gold_dim)
                }
            }
            .padding(12)
            .background(palette.card)
            .overlay(Rectangle().stroke(palette.line, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
        .contextMenu {
            if !entry.is_dir {
                Button {
                    Task { if let url = await model._00246_decrypt(entry) { preview = url } }
                } label: { Label("Open", systemImage: "eye") }
                Button {
                    Task { if let url = await model._00246_decrypt(entry) { sharing = url } }
                } label: { Label("Share / Save", systemImage: "square.and.arrow.up") }
            }
            Button {
                new_name = entry.name
                renaming = entry
            } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) { deleting = entry } label: { Label("Delete", systemImage: "trash") }
        }
    }

    func _00322_actions() -> some View {
        HStack(spacing: 8) {
            Button { picking = true } label: { _00302_outline(glyph.file_import, "FILES") }
                .buttonStyle(.plain)
            PhotosPicker(selection: $photo_items, maxSelectionCount: 50, matching: .any(of: [.images, .videos])) {
                _00302_outline(glyph.photos, "PHOTOS")
            }
            .buttonStyle(.plain)
            Button {
                new_name = ""
                naming = true
            } label: { _00302_outline(glyph.folder_plus, "FOLDER") }
                .buttonStyle(.plain)
        }
        .disabled(model.busy)
        .opacity(model.busy ? 0.5 : 1)
    }

    func _00325_drop(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

struct preview_view: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> preview_source { preview_source(url: url) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

final class preview_source: NSObject, QLPreviewControllerDataSource {
    let url: URL

    init(url: URL) { self.url = url }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
}

struct share_view: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
