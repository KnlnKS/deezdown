import DeezDownKit
import SwiftUI

struct SettingsScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings(settings: $model.settings)
            }
            Tab("Naming", systemImage: "textformat") {
                NamingSettings(settings: $model.settings)
            }
            Tab("Artwork", systemImage: "photo") {
                ArtworkSettings(settings: $model.settings)
            }
            Tab("Tags", systemImage: "tag") {
                TagsSettings(settings: $model.settings)
            }
            Tab("Metadata", systemImage: "slider.horizontal.3") {
                MetadataSettings(settings: $model.settings)
            }
            Tab("Account", systemImage: "person.crop.circle") {
                AccountSettings()
            }
        }
        .frame(width: 560, height: 460)
        .tint(.brand)
    }
}

private struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form { content() }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsSignOut = false

    var body: some View {
        let active = model.summary.active
        SettingsForm {
            if let user = model.user {
                HStack(spacing: 12) {
                    ArtworkView(picture: Artwork(md5: user.pictureMD5, kind: .user), side: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(user.name).font(.headline)
                        Text("\(user.plan) · \(user.country)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Sign Out") { if active > 0 { confirmsSignOut = true } else { model.signOut() } }
                        .confirmationDialog(
                            "Sign out and cancel \(active == 1 ? "1 download" : "\(active) downloads")?",
                            isPresented: $confirmsSignOut
                        ) {
                            Button("Sign Out", role: .destructive, action: model.signOut)
                        } message: {
                            Text("Downloads that haven't finished are canceled. Retry them once you sign in again.")
                        }
                }
            } else {
                Text("Not signed in").foregroundStyle(.secondary)
            }
        }
    }
}

private struct GeneralSettings: View {
    @Binding var settings: DownloadSettings

    var body: some View {
        SettingsForm {
            Section("Downloads") {
                LabeledContent("Location") {
                    HStack(spacing: 6) {
                        Text(settings.downloadLocation)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseFolder)
                    }
                }
                Picker("Quality", selection: $settings.maxBitrate) {
                    ForEach(TrackFormat.selectable, id: \.self) { format in
                        Text(format.displayName)
                            .tag(format)
                    }
                }
                .help("Playback streams at this quality too, and 360 Reality Audio as FLAC")
                Toggle("Fall back to a lower quality when unavailable", isOn: $settings.fallbackBitrate)
                Toggle("Search Deezer for an alternative when a track fails", isOn: $settings.fallbackSearch)
                Toggle("Try other releases with the same ISRC", isOn: $settings.fallbackISRC)
                Stepper(
                    "Simultaneous downloads: \(settings.queueConcurrency)",
                    value: $settings.queueConcurrency, in: 1...16
                )
            }

            Section("Existing files") {
                Picker("When a file already exists", selection: $settings.overwriteFile) {
                    ForEach(OverwriteMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }

            Section("Extras") {
                Toggle("Write an .m3u8 playlist file", isOn: $settings.createM3U8File)
                if settings.createM3U8File {
                    CodeField(
                        "Playlist filename", text: $settings.playlistFilenameTemplate,
                        tokens: PathBuilder.collectionTokens
                    )
                }
                Toggle("Write .lrc synced lyrics files", isOn: $settings.syncedLyrics)
                Toggle("Log failures to errors.txt", isOn: $settings.logErrors)
                Toggle("Log tracks found by search to searched.txt", isOn: $settings.logSearched)
            }

            Section {
                CodeField("Run after each download", text: $settings.executeCommand, prompt: "Shell command")
            } footer: {
                Text("%folder% and %filename% are replaced with the download's folder and, for a single track, its file.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: settings.downloadLocation)
        if panel.runModal() == .OK, let url = panel.url {
            settings.downloadLocation = url.path(percentEncoded: false)
        }
    }
}

private struct NamingSettings: View {
    @Binding var settings: DownloadSettings

    var body: some View {
        SettingsForm {
            Section("Filenames") {
                CodeField("Single track", text: $settings.tracknameTemplate, tokens: PathBuilder.trackTokens)
                CodeField("Album track", text: $settings.albumTracknameTemplate, tokens: PathBuilder.trackTokens)
                CodeField("Playlist track", text: $settings.playlistTracknameTemplate, tokens: PathBuilder.trackTokens)
            }

            Section("Folders") {
                Toggle("Artist folder", isOn: $settings.createArtistFolder)
                if settings.createArtistFolder {
                    CodeField("Artist folder name", text: $settings.artistNameTemplate, tokens: PathBuilder.artistTokens)
                }
                Toggle("Album folder", isOn: $settings.createAlbumFolder)
                if settings.createAlbumFolder {
                    CodeField("Album folder name", text: $settings.albumNameTemplate, tokens: PathBuilder.albumTokens)
                }
                Toggle("Playlist folder", isOn: $settings.createPlaylistFolder)
                if settings.createPlaylistFolder {
                    CodeField("Playlist folder name", text: $settings.playlistNameTemplate, tokens: PathBuilder.playlistTokens)
                }
                Toggle("CD folder for multi-disc albums", isOn: $settings.createCDFolder)
                Toggle("Folder for single tracks too", isOn: $settings.createSingleFolder)
                Toggle("Album structure inside playlists", isOn: $settings.createStructurePlaylist)
            }

            Section("Track numbers") {
                Toggle("Pad track numbers", isOn: $settings.padTracks)
                if settings.padTracks {
                    Stepper(
                        settings.paddingSize == 0 ? "Width: automatic" : "Width: \(settings.paddingSize)",
                        value: $settings.paddingSize, in: 0...8
                    )
                    Toggle("Pad single digits to two", isOn: $settings.padSingleDigit)
                }
                TextField("Replace illegal characters with", text: $settings.illegalCharacterReplacer)
            }
        }
    }
}

/// A field for text that's taken to the letter, set in the monospace that says so, beside a menu
/// of the placeholders it understands when it has any. The field hides its own label, so the
/// form's label beside it keeps the form's face.
private struct CodeField: View {
    var title: String
    @Binding var text: String
    var prompt: String
    var tokens: [String]

    init(_ title: String, text: Binding<String>, prompt: String = "", tokens: [String] = []) {
        self.title = title
        _text = text
        self.prompt = prompt
        self.tokens = tokens
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, text: $text, prompt: Text(prompt))
                    .labelsHidden()
                    .font(.system(.callout, design: .monospaced))
                if !tokens.isEmpty {
                    Menu {
                        ForEach(tokens, id: \.self) { token in
                            Button("%\(token)%") { text += "%\(token)%" }
                        }
                    } label: {
                        Label("Insert Placeholder", systemImage: "curlybraces").labelStyle(.iconOnly)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Insert a placeholder")
                }
            }
        }
    }
}

private struct ArtworkSettings: View {
    @Binding var settings: DownloadSettings

    var body: some View {
        SettingsForm {
            Section("Embedded") {
                Toggle("Embed cover art in tags", isOn: $settings.tags[.cover])
                Stepper(
                    "Size: \(settings.embeddedArtworkSize) px", value: $settings.embeddedArtworkSize,
                    in: 100...Artwork.maximumSize, step: 100
                )
                Toggle("Embed as PNG", isOn: $settings.embeddedArtworkPNG)
                Toggle("UTF-8 cover description (iTunes fix)", isOn: $settings.tags[.coverDescriptionUTF8])
            }

            Section("Saved alongside the music") {
                Toggle("Save album cover", isOn: $settings.saveArtwork)
                if settings.saveArtwork {
                    CodeField("Cover filename", text: $settings.coverImageTemplate, tokens: PathBuilder.albumTokens)
                    Picker("Format", selection: $settings.localArtworkFormat) {
                        Text("JPEG").tag("jpg")
                        Text("PNG").tag("png")
                        Text("Both").tag("jpg,png")
                    }
                }
                Toggle("Save artist image", isOn: $settings.saveArtworkArtist)
                if settings.saveArtworkArtist {
                    CodeField(
                        "Artist image filename", text: $settings.artistImageTemplate,
                        tokens: PathBuilder.artistTokens
                    )
                }
                Stepper(
                    "Size: \(settings.localArtworkSize) px", value: $settings.localArtworkSize,
                    in: 100...Artwork.maximumSize, step: 100
                )
                Stepper(
                    "JPEG quality: \(settings.jpegImageQuality)", value: $settings.jpegImageQuality,
                    in: 40...100, step: 5
                )
            }

            Section {
                Toggle("Show cover art on files in Finder", isOn: $settings.finderArtwork)
            } footer: {
                Text("Finder reads embedded art from MP3 but not from FLAC, so the cover is attached as the file's icon instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct TagsSettings: View {
    @Binding var settings: DownloadSettings

    private static let toggles: [(field: TagSettings.Field, title: String)] = [
        (.title, "Title"), (.artist, "Artist"), (.album, "Album"), (.albumArtist, "Album artist"),
        (.trackNumber, "Track number"), (.trackTotal, "Track total"), (.discNumber, "Disc number"),
        (.discTotal, "Disc total"), (.genre, "Genre"), (.year, "Year"), (.date, "Date"), (.length, "Length"),
        (.isrc, "ISRC"), (.barcode, "Barcode"), (.bpm, "BPM"), (.label, "Label"), (.explicit, "Explicit"),
        (.replayGain, "Replay gain"), (.lyrics, "Lyrics"), (.syncedLyrics, "Synced lyrics"), (.composer, "Composer"),
        (.involvedPeople, "Involved people"), (.copyright, "Copyright"), (.source, "Source"), (.rating, "Rating"),
        (.saveID3v1, "ID3v1 tag"),
    ]

    var body: some View {
        SettingsForm {
            Section("Write these tags") {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                    ForEach(Self.toggles, id: \.field) { toggle in
                        Toggle(toggle.title, isOn: $settings.tags[toggle.field])
                    }
                }
            }

            Section("Artists") {
                Picker("Multiple artists", selection: $settings.tags.multiArtistSeparator) {
                    ForEach(ArtistSeparator.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Write the ARTISTS tag as well", isOn: $settings.tags[.artists])
                    .disabled(settings.tags.multiArtistSeparator == .standard)
                Toggle("Separate MP3 multi-value tags with nulls", isOn: $settings.tags[.useNullSeparator])
                Toggle("Single album artist only", isOn: $settings.tags[.singleAlbumArtist])
                Toggle("Tag playlists as compilations", isOn: $settings.tags[.savePlaylistAsCompilation])
            }
        }
    }
}

private struct MetadataSettings: View {
    @Environment(AppModel.self) private var model
    @Binding var settings: DownloadSettings
    @State private var confirmsReset = false

    var body: some View {
        SettingsForm {
            Section("Titles") {
                Picker("Featured artists", selection: $settings.featuredToTitle) {
                    ForEach(FeaturedTitleMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Remove \"(Album Version)\"", isOn: $settings.removeAlbumVersion)
                Toggle("Remove duplicate artist names", isOn: $settings.removeDuplicateArtists)
                Toggle("Keep \"Various Artists\"", isOn: $settings.albumVariousArtists)
                Picker("Title casing", selection: $settings.titleCasing) {
                    ForEach(TextCasing.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Artist casing", selection: $settings.artistCasing) {
                    ForEach(TextCasing.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }

            Section {
                CodeField("Date format", text: $settings.dateFormat)
            } header: {
                Text("Dates")
            } footer: {
                Text("Y, M and D stand for the year, month and day, as in Y-M-D or D/M/Y.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Button("Reset All Settings…", role: .destructive) { confirmsReset = true }
                    .confirmationDialog("Reset every setting to its default?", isPresented: $confirmsReset) {
                        Button("Reset All Settings", role: .destructive, action: model.resetSettings)
                    } message: {
                        Text("The download location, naming, artwork, tag and metadata choices all go back to how they started.")
                    }
            } footer: {
                Text("Restores every setting on every tab to its default.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
