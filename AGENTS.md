# Sonora for iOS

A SwiftUI interface over the Rust crates of
[sonora-core](https://github.com/sonorahq/sonora-core), which the desktop app uses too. Its crate `mobile`
wraps them in one object that UniFFI turns into Swift. `App/Sources/` is the
app: `Model/` mirrors what the core reports, `Shell/` holds the bar, the player's stage and the
cards pages open as, `Look/` the type, colours and icons, and `Views/` the screens.

There is no Rust here. `scripts/core` fetches the built library with its bindings, once for every
`core.lock`, which names a commit of sonora-core and the sha256 of its archives. A change to the core lands
there first. Then run its workflow `mobile` (`gh workflow run mobile.yml -R sonorahq/sonora-core`), wait for it
and run `scripts/core --pin <commit>` here with the full commit it built. Move the Android app along.

## Rules

- The core decides, Swift shows. Queue order, what plays next, sign-in flows and lyrics ranking
  live in the Sonora crates. When the phone needs a rule the desktop already has, call the crate.
  Do not write it again in Swift.
- The crate `mobile` wraps and translates, for both phones. A behaviour the desktop needs too belongs in
  the crates under it, where `logic` holds the rules of listening and `archive` what is kept on disk.
- Every track the core hands to Swift is remembered by id in the accounts' pool. Swift names
  tracks by provider slug and id when it asks to play them, and never sends a track back.
- The first screen waits for no account. Every kept one is listed at the start as `opening`, and a
  call that needs its session gets it from `Accounts::arrived`, which waits for the first try.
- A picture from the web comes through `ImageStore`, which asks the core for it. Another listener or a server
  may have picked its address, and only the core checks where that leads. No `URLSession` loads anything, and
  `Info.plist` allows plain http in web pages alone. The core opens its own connections, which that does not touch.
- One account is in use at a time. Going to another one stops the music, empties the queue and closes every
  open page (`AppModel.settle`). What leads to another account's music, such as a link, switches to it first.
- The core calls Swift from its own threads. A listener hops to the main actor before it touches
  anything a view reads.
- The app runs on iOS 18 and later, as `MinimumOSVersion` in `App/Info.plist` says. `scripts/build` reads it
  from there. Guard anything newer with `#available`.
- The look is Apple Music's layout with the desktop app's own marks: Inter in Apple's text styles,
  round concentric corners, an accent read from the page's cover or the playing one, a heart for likes,
  the "E" badge. Bars stay dark enough in the dark theme, and light enough in the light one, to read over
  any cover.
- The weight of a text follows from what it is, as `TypeStyle` says. The name of a page, an album, an artist or
  the song in the full player is bold. The heading of a section, the song in the bar and a large button are
  semibold. The name of an item and a small button are medium. Only second lines, running text and the system's
  list rows are regular.
- `Appearance` holds the theme (the phone's, dark or light), the adaptive theme and the black one, and works
  out the colours `Theme` hands on. The dark theme lies on pure black unless `amoled` is off. Then it is the
  desktop's, with the desktop's wash of the playing cover's hue over its grounds, and the light theme always
  is. A page draws in `Theme.ink` at an opacity and never in white or black, and sinks into `Theme.background`.
- What scrolls under the clock of a tab blurs into the system's soft scroll edge (`StatusShade`), which needs no bar
  there. The style is named, since the automatic one leaves the clock hard to read over a white cover. Before iOS 26
  and with Reduce Transparency, where the system draws a solid strip, the page sinks into its colour instead.
  Private API has no place in the app, not even behind a check, since its names stay in the binary.
- The full player is dark in every theme and wears `Player.sleeve`, the cover's own colours, even while the
  adaptive theme is off. Everything else wears `Player.palette`.
- Liquid Glass is the only look. There is no setting for it and no other look to keep up. A button takes
  its glass from `.ground(tint:in:)` and its style from `GroundPress`. The bar is `LiquidBar` in
  `Stage.swift`.
  Glass cuts off what lies on it at its own edge, so a lens that swells past it, as in `ModeCapsule`,
  is a view between the glass and the icons.
- The bar has three looks (`BarLook`): the song in a
  hollow of the slab after Safari's bottom bar, the slab without the hollow, and two pieces with the
  sizes of the system's own tab bar, which were read off a `UITabBarController` with a bottom accessory,
  all but the song, which is higher for the sake of its cover.
  Beside those the search has a round button, which stays in the folded bar. A slab has it as its last tab.
- The pill behind a tab of the two pieces lifts as a lens under a finger. The glass is the system's, and
  `LensDrawing` bends the icons over it, since clear glass blurs what lies under it.
- Icons come from the desktop's Lucide set through `Icon`. No SF Symbols and nothing drawn by hand.
  A control the system draws by itself, such as the way back or the arrow of a list row, keeps its own.
- The accounts, the sign-ins and the settings are the system's: a grouped `List` with its rows, switches,
  pickers, steppers and sliders (`StackPage` with `room: .list`, or `.fitting` for a sheet as tall as its
  rows), in Inter and with Lucide icons. Switches are the system's green everywhere. A list row cuts its
  content to its round corners. `StackPage` gives the rows `Theme.row`, and one that answers a finger is
  `.painted()`. That colours the system's ground, which alone lights up and rounds with a swipe.
- The buttons behind a swiped row are round everywhere, in the system's lists and in `RowActions`.
- A sheet that is a stack of pages (`SheetStack`: the accounts, the settings, the sign-ins) is solid at every height and
  in one colour with its pages. Only its buttons are glass. On glass, which the system turns solid as the sheet grows,
  the rows, the page and the light under a finger all changed while it moved. Sheets of one page (`SheetPage`) are glass.
- A height a sheet reads from its layout is taken in whole points, or two layouts a rounding error apart answer each
  other forever and the app freezes.
- A push or a pop wraps each page in a layer that clips it. `StackHook.unclip` takes that away, or the page ends at the
  old height of its sheet.
- A page keeps the old height of its sheet until its push is over, however long that takes. `SheetStand` settles, and
  takes back the room its lists have below the sheet, only after that. A fixed time cuts the list off on a busy phone.
- Pages of a sheet move by the system's push alone.
- A genre lies on its own ground (`GenreGround`). A picture melts into its own blurred light at the foot,
  and a genre without one is a light behind ribbed glass whose hue follows from its name. No ribs go
  over a picture.
- The search field at rest is a stand-in in the page, and the open one lies over it (`SearchPage`). They
  swap only while both are in the same place. A list that moves with the field moves inside its scroll
  view, since a scroll view that is moved itself works out its insets anew and jumps.
- SwiftUI gives an animation of a small distance 60 to 80 frames a second on the iPhone, and a display link
  beside it does not change that. What has to run at 120 is worked out by a `FrameClock` and read only by
  small modifiers, as in `SearchRise`.
- The rim of glass is drawn over what the glass holds and ignores `.opacity`. A surface that turns into
  glass fades out in a layer above it.
- `DotField` is a faint accent around the mark of the welcome and of the page after it, and around the tick
  after a sign-in. It never carries a page, draws a glyph or lies behind text.
- The tab New shows what the core's `novelty` says a service has: its editors' picks, the releases of
  followed artists or, for the listener's own server, its albums by year.
- The page of an account (`ProfilePage`) opens on every service the core has account pages for, and what it
  leaves out has no button: `followed` is empty where nobody can follow, `listed` false where the people around
  the account are not told, and `Account.page` empty for a guest. An account that puts out music is an artist
  too. The core keeps the two follows in step, and `ProfileModel` reads what it holds after either.
- The button after Play on a page is the heart. Where there is none, on one's own playlists and for a guest, it is the
  download, and the radio where nothing can be downloaded (`OtherButton`).
- The favorite songs are downloaded as a whole (`Downloadable.favorites`), and the core follows the likes from then on.
  The shelf of every song of the listener's own server has no such button.
- A control that explains itself has no caption. The tabs of the bar in two pieces have theirs,
  as Apple's do.
- Every text the listener reads is a Fluent message in `i18n/<locale>.ftl`. `scripts/strings` turns them into the `.lproj`
  folders of the app and the widgets and into `Words.swift` before every build, so `common-show-all` is
  `Words.commonShowAll`. Take a text from the desktop where it has one: `scripts/fluent.py sync CHECKOUT common-show-all`
  copies the message in every language from a checkout of sonora on main, or of sonora-android. Without keys it fills in
  what a locale lacks, where the English text is the same in both apps. Messages from the desktop follow its later
  changes until they are edited here. A text only the phone has is written into `en-US.ftl`, and the English wording
  of a desktop message may be changed there too. Other locales may lag and show English. Log messages stay in English.
- The core names its texts by Fluent key, such as the title of a shelf, a heading of a list or a role in the credits.
  Show them through `Words.translated`, which leaves a title a service wrote as it is. A new key of the core has to be
  synced here.
- The layout runs from left to right in every language, Persian too, since much of it is placed by hand from the left.
  `WindowDress` sets that for the app and `Sized` for the widgets.
- The settings show what the account in use has a use for, by the desktop's conditions. The core's
  `Preferences` decides that, and a value it leaves out has no row.
- A page opens as a card from the cover that was tapped (`zoomSource`) and closes back into it when
  that cover is still on screen. Otherwise it slides away. Every drag can be caught and turned back.
  A page goes back by a drag from the left edge of the screen, 44 pt wide, and by nothing else
  that goes sideways. A pull down from the top of its list closes a card.
- A closed page is kept whole beside the pile of its tab (`CardStack.kept`), the last eight of all tabs for up to
  an hour, and the same view comes back scrolled to its top. A page that has to look again at what may have changed
  says so in `card.returns`, and `card.tidies` ends what nobody expects to find again, such as an open search. One that
  did not load, or whose playlist was deleted, is not kept (`card.keeps`).
- A page that is opened again has all its content from the first frame, also when its view is no longer kept. Its
  `init` takes what the core has at hand (`keptAlbum`, `keptArtist`, `keptPlaylist`, `keptBrowse`) or what `LastShown`
  holds, and what may have changed is read again behind that.
- Every song of an artist is on `ArtistSongsPage`, which the favorites link of the artist page opens with that filter
  on. The core has the popular songs and all favorites at once and reads the others when `finishArtistSongs` asks for
  them, so only a list without that filter waits. The order is kept for all artists, and the filters last for one visit.
- Play on a page starts all that its origin names, which the core reads. A list that is a part of it or has an order of
  its own passes `listed`, and then its rows play as they are shown.
- A song's page only grows at its end. `SongModel` asks for every part at once, and a part shows when all before it
  have answered (`stands`). What `SongFeatures` promises has its room from the first frame.
- Comments have one list, one row and one field for every place (`Views/Comments`), over one `Discussion` a song that
  `AppModel.discussions` keeps with its draft. A comment goes to the moment at which the field took the keyboard.
  The comments on the playing song are a mode of the player, with the waveform in place of the seek bar. Those on
  any other song have a page.
- A service may want a captcha before it takes a comment or a like. The core files it, and `CheckHost` shows it
  over whatever is open. The call waits and goes on by itself.
- State that only a lazy list inside `LoadView` reads may not draw it anew. Read it in the `body` and hand it down.
- The core says what each list of an artist's releases shows (`DiscographyList`): an album once, as its plainest version, and
  no single in the whole list that only gave out songs of a later album. It hands out only what nothing it still reads
  can move or take away. The rest has skeletons, and `growReleases` asks for more.
- Skeletons stand there from the first frame, also while their page opens as a card. Only their breathing and the
  rows that replace them wait for `card.rests()`.
- What takes the place of a skeleton only fades in. An `.animation(_:value:)` over a text also moves it from where its
  blank was, so the opacity gets an animation of its own (`ghosted`).
- A picture that fades in lies over a ground that has its size already (`Color.clear.overlay`). In a `ZStack` that was
  empty before, `withAnimation` also moves it from the middle to its place.
- Rows come onto a page only once `card.rests()` has returned. A list that gets them while the page flies back
  to its place stays scrolled by a few points.
- A dragged card holds on to its place like a magnet (`PageCard.drag`) and jumps to the finger where
  letting go would close it, without a haptic. A page that slides stays under the finger. What closes
  either is reckoned from the finger, never from where it is drawn, so a quick swipe always works.
- `AxisPan` works only through `.gesture`. `.simultaneousGesture` never starts it.
- A finger on the seek bar moves `Player.scrubbed` and the song follows when it lifts. What shows the
  place of the song, such as the lyrics, reads `place(at:)`. What reckons with it reads `position(at:)`.
- What moves slowly moves by parts of a pixel. `.offset` and `contentOffset` round to whole ones, and
  so does a `TextRenderer` for each letter, which makes a slow text tremble. Lyrics go through
  `Shifted`, `bounds.origin` and `.disablesSubpixelQuantization`, and come to rest on whole pixels.
- The timed lyrics lie in the system's scroll view (`SheetBed`). Under a finger it moves them and their
  places in it stay. With the song `SheetModel` tells it where to be and sets both in one frame. A change
  of the whole sheet reaches only the lines in sight, and what changes with every frame has a view of
  its own that reads it. A frame of a scroll has 8.3 ms, on phones half as fast as the newest.
- A text with no room for its end fades out (`fadesOut`). One that stands alone, such as the playing
  song's name and artists in the bar and in the full player, also runs past now and then (`runsPast`).
  Rows of a list and the place a song plays from never do.
- Menus for songs, albums, playlists and artists all come from `Views/Parts/Menus.swift`.
- Apple Music plays through the system's player for apps (`SystemPlayerHost`), which needs the
  listener's leave and a plan on the phone's Apple account but no developer token, so it asks nothing
  of how the app was signed. What it cannot play goes to Apple's web player in a hidden web view
  (`WebPlayerHost`). There is no Widevine on iOS and none is to be added.
- The lock screen's buttons act on the system player's own queue and never reach the app.
  The core's `systemplayer.rs` reads them from what the player did, and keeps the next song in line.
- `Suggestions` tells the system of every album, playlist, artist and station the listener starts, as an
  `INPlayMediaIntent`. iOS offers the latest of all apps on the lock screen and in Control Center while nothing plays.
  It takes only an intent that names a container and nothing else, from an app whose `Intents.intentdefinition` lists
  that combination, and leaves the app out without a word otherwise. That needs no Siri entitlement.
- To play a suggestion the system starts the app behind the lock screen and waits ten seconds for an answer. Nothing
  on that way may wait for a view to appear.
- The widgets (`App/Widgets`) run without the core. `WidgetFeed` writes a `WidgetBoard` and its covers into the folder of
  the app group, and a widget only reads them. A copy that was signed without the group shows empty widgets.
- A button of a widget is an intent in `App/Shared`, and the system runs it in the app, which it starts in the background.
  The build has no tool that extracts the metadata of intents, so `App/Shared/intents.json` holds it by hand. A new intent
  or a changed parameter has to be added there too, or its button does nothing.
- The widgets on the home screen follow Apple Music's: small covers inside the margins, a heading, rows that end in a
  round play button, and no picture or gradient under a text. On a clear or tinted home screen everything but the covers
  is one ink on the system's glass (`WidgetInk`), and the covers keep their colours.
- A touch on a widget counts only where something is drawn, unless the label of the button has a `contentShape`.
- A Spotify account that is denied its audio keys plays through Spotify's own app or another device
  of the account (the core's `connect.rs`). The queue stays Sonora's and the device gets the next songs
  as a list. Debug builds rehearse it without such an account: start the app with
  `SONORA_REHEARSE_DENIAL` set to the slug of a signed-in account. There is no way around the denial
  and none is to be added.
- A Sonora Session is kept in step by the player task itself (the core's `player/listening.rs`), by the
  rules of the desktop's `state::listening` over the crate `rooms`. Playback changed for the session
  goes through `locally`, so it is not shared back. A call or headphones that come off are
  `stand_aside`, which pauses this phone alone.
- The playback the devices of a Sonora account share is called Sonora Remote in every text, though the title of its sheet
  is Devices. `OwnAccount.remote` is false without an account and while the listener has it off. The button of
  the devices stays in the full player either way, since its sheet also leads to the outputs of the phone.
- `AccountStep` offers the Sonora account once, after the very first service. Whoever has been on Home before never sees
  it, which the setting `onboarded` keeps.
- The Sonora account (`OwnAccount`) stands apart from the services. While another of its devices is the chosen one, the
  core's reports and every tap are about that device, and `Player.away` names it. What concerns this phone alone, such as
  the lock screen, the audio session and calls, asks `Player.soundsHere` or `Player.away` first. The devices come from
  `deviceRows` and are told apart by `id`, since two can share a name. `DeviceSheet` lists Spotify's own devices, which
  are something else.
- `SystemPlayerHost` empties Apple's player while another device has the music, or its paused song would stay on the lock
  screen. The core never hears of that, and the player gets its songs back with the next call that needs them.
- An app cannot catch the volume buttons. `Loudness` reads the phone's volume from the audio session and sets it with
  the slider of an `MPVolumeView` that is in the window for a moment only. The volume of another device has a slider of
  its own in `OwnDevicesSheet`.
- Do not use MusicKit's catalogue requests. They need a developer token, which a copy somebody
  signed themselves cannot get.

## Building and checking

- Releases are built by Xcode on a Mac, in the workflow `release`. A tag `v0.1.0`, which has to match the version in
  `App/Info.plist`, makes a draft release with the IPA, and `gh workflow run release.yml` only builds one. Nothing built
  on Linux is published, since Apple's agreements want its SDKs on a Mac and App Store Connect wants a build by Xcode.
- Xcode takes `@State` as the macro of the SDK, which `scripts/sdk` removes for Linux. Code that compiles on one side
  can fail on the other.
- For development the build needs no Mac. `scripts/build` also runs on Linux with swift.org's toolchain, `ld64.lld` and
  Apple's SDKs, which `IOS_SDKS` names (default `~/sdks`). `scripts/sdk` takes the SDKs out of an `Xcode.xip`
  and patches them so that `@State` compiles. Neither they nor Apple's simulator runtimes ever enter the repository.
- `flake.nix` has all of that but the SDKs, with the toolchain in `nix/swift.nix`. A new Xcode may need a newer Swift:
  move the version there and in `README.md` together.
- The app lands in `build/sim/Sonora.app`. `--device` builds for an iPhone into `build/device` instead, and
  `--release` optimizes.
- `scripts/ipa` turns the iPhone build into `build/Sonora-VERSION.ipa`, the file to publish. It signs without a certificate,
  only to name the app group of `App/group.entitlements`. AltStore and SideStore read the group from that signature, and an
  app zipped without it gets empty widgets.
- `scripts/appstore` signs the build for App Store Connect, where Apple notarizes it for AltStore PAL. The workflow
  `release` runs it for a tag, or with `gh workflow run release.yml -f upload=true`. Nothing is submitted for review
  by itself. Each bundle has its own `PrivacyInfo.xcprivacy`, which has to name every API Apple wants a reason for.
- `scripts/sources` writes the sources of AltStore and SideStore, and the workflow `sources` publishes them on GitHub Pages
  after every release. Never move their addresses, since everybody who added one would have to add it again. The texts are in
  `altstore/source.json`, and `altstore/pal.json` lists what Apple notarized. The stores refuse an app whose permissions are
  not in its source, so a new entitlement has to be in `App/group.entitlements` too.
- To try a change to the core before it has a build, set `SONORA_CORE` to a checkout of sonora-core.
  `scripts/build` then compiles that one, which takes clang, `llvm-ar`, rustup and its target `aarch64-apple-ios-sim`
  or `aarch64-apple-ios`.
- The app icon is the desktop's `assets/icon.svg`. `App/AppIcon/AppIcon.icon` is its Icon Composer source
  with the default, dark and tinted looks, and iOS makes the clear ones from the tinted. `scripts/icon`
  compiles it into `App/Resources/Assets.car` with accord, since Apple's `actool` needs a Mac, and
  the result is committed. The loose PNGs `CFBundleIcons` names are the default look for whatever
  does not read the catalog.
- No SwiftUI macro plugins on Linux: no `#Preview`, `@Entry`, `@Animatable`, `@Previewable`.
- Check a change in the iOS Simulator before it lands. The bundle comes out unsigned.
- The core writes its log to `Library/Caches/sonora/core.log` inside the app's container, and keeps
  the logs of the three launches before as `core.1.log` to `core.3.log`. A log that reaches 2 MB
  loses its older half.
