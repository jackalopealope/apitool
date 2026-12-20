# Wiki Native

A native iOS Wikipedia browser built with SwiftUI. Articles are fetched from Wikipedia's APIs and rendered with native SwiftUI views — text, headings, lists, images, tables, and references are all native UI.

**No web engine anywhere.** The app contains no web view of any kind. Wikipedia links navigate inside the app; non-Wikipedia links warn first (strict mode, on by default) and only ever open in your default browser after you confirm, or get copied to the clipboard. The single exception is Apple's system auth sheet, used only for Spotify sign-in (Spotify requires a web authorization page; the sheet is Apple's, runs outside the app's UI, and is documented in section 6). Spotify playback happens in the Spotify app — Wiki Native browses and controls it. YouTube videos play natively inside Wiki Native with AVPlayer over direct stream URLs (section 5); the official YouTube app remains one tap away as a fallback.

Features:

- Search with live suggestions, thumbnails, and extracts
- Article view with table of contents, in-app link navigation, reference jumping, infoboxes and tables as native lists
- Featured article, On This Day, and Random article on the home tab
- Bookmarks (pointers), reading history, and true offline saves (full article snapshot + images stored on the phone, readable with zero network)
- Signing-expiry countdown with notifications at 48h and 12h before your sideload signature expires
- Text size, theme, and Wikipedia language edition settings; Dynamic Type and VoiceOver support
- **YouTube tab** (needs a free YouTube Data API key, section 5): search on submit with quota tracking and caching, video pages with chapters parsed from the description, channel and playlist pages, read-only comments, local Watch Later and watch history with resume positions, optional device-code sign-in for your subscriptions feed and playlists. Videos play in-app with AVPlayer over direct stream URLs resolved through YouTube's internal player API (no web view, no embedded player page); chapters seek in place, and a "YouTube app" button hands off at the current position when you prefer the official app. Note: direct-stream playback is the route third-party clients use and sits outside YouTube's official embed terms — YouTube can change its stream checks over time, in which case some videos may refuse to resolve until the resolver is updated; the app-handoff button always works. Because playback no longer opens the YouTube app, Screen Time limits on the YouTube app do not count in-app viewing
- **Spotify tab** (needs a free Spotify client ID, section 6): search, your library, playlist/artist/album pages, likes, queue, and full playback control through the Spotify app (App Remote, with Web API fallback), plus a now-playing mini-bar. Signed-out browse mode plays 30-second previews
- **Wikidata** (Wiki tab → Wikidata): entity search and random entities, full statement lists with resolved labels, tap-through between entities, Commons images and categories, links out to every Wikipedia edition that has the article, and offline entity saves (Library → Entities). Articles with a Wikidata item get an atom button in the toolbar that jumps straight to the entity. No API key needed
- **Wikimedia Commons** (Wiki tab → Commons): Picture of the Day, featured pictures, random files, and media search in a native grid; file pages show the image, description, author, license, dimensions, and date, with offline saves (Library → Media). No API key needed

Requirements: iOS 17.4 or later. Bundle ID: `com.wikinative.browser`.

---

## 1. Build the IPA with GitHub Actions (no Mac needed)

You need a free GitHub account. The workflow in `.github/workflows/build-ipa.yml` builds an unsigned IPA on a macOS runner; AltStore re-signs it with your Apple ID on install, so the IPA must stay unsigned.

1. Create a new GitHub repository (private is fine), e.g. `WikiNative`.
2. Push this whole project folder to it:

   ```sh
   cd wikipedia-native
   git init
   git add .
   git commit -m "Wiki Native 1.0"
   git branch -M main
   git remote add origin https://github.com/<your-username>/WikiNative.git
   git push -u origin main
   ```

   Or use GitHub's web upload ("Add file → Upload files") if you prefer not to use git locally. Make sure `project.yml`, the `WikiNative` folder, and `.github/workflows/build-ipa.yml` all land in the repo root — the workflow file must be at exactly `.github/workflows/build-ipa.yml` or Actions will not see it.

3. In the repo, open the **Actions** tab. The push starts the "Build WikiNative IPA" workflow automatically. You can also run it manually: Actions → Build WikiNative IPA → **Run workflow**.
4. When the run is green, open it and download the **WikiNative-unsigned** artifact at the bottom. Unzip it to get `WikiNative-unsigned.ipa`.
5. Get the IPA onto your iPhone: AirDrop it to yourself, save it in Files via iCloud Drive / Google Drive, or keep it on the Windows PC and pick it from AltServer (step 2.8 below).

What the workflow does: installs XcodeGen, generates `WikiNative.xcodeproj` from `project.yml`, builds Release for `iphoneos` with `CODE_SIGNING_ALLOWED=NO`, wraps the `.app` in a `Payload` folder, and zips it as the IPA.

To update the app later: change the code, push, download the new IPA, and install it over the old one in AltStore. Installing over the top keeps your bookmarks, history, and offline saves. Deleting the app first wipes them.

---

## 2. Sideload with AltStore Classic (Windows)

AltStore Classic signs the app with your own Apple ID. A free Apple ID works: signatures last **7 days** and you can have **3 sideloaded apps** active at once (AltStore itself counts as one). AltStore refreshes signatures in the background, so day-to-day you mostly ignore this.

### 2.1 One-time PC setup

1. On the Windows PC, install **iTunes** and **iCloud** from **apple.com** — *not* the Microsoft Store versions. AltServer cannot use the Store versions; if they are installed, uninstall them first.
2. Download **AltServer for Windows** from altstore.io and run the installer. AltServer lives in the system tray (the arrow by the clock). Run it as administrator if it will not start.

### 2.2 Connect the iPhone

3. Plug the iPhone into the PC with a USB-C **data** cable (a charge-only cable will not work). Unlock the phone and tap **Trust** if asked.
4. In iTunes on the PC, select the iPhone and tick **Sync with this iPhone over Wi-Fi**, then **Apply**. This is what lets AltStore refresh later without the cable.

### 2.3 Install AltStore

5. Click the AltServer tray icon → **Install AltStore** → your iPhone. Sign in with your Apple ID when prompted and approve the two-factor prompt. Your password goes to Apple through AltServer on your PC — never type it anywhere else. A second, free Apple ID used only for sideloading is a common choice and keeps your main account out of it.
6. On the iPhone: **Settings → General → VPN & Device Management** → tap your Apple ID profile → **Trust**.
7. Turn on Developer Mode: **Settings → Privacy & Security → Developer Mode** → on → **Restart** → after the restart tap **Turn On** and enter your passcode. The Developer Mode switch only appears after the first sideloaded app (AltStore) is on the phone, so do this step after step 5, not before.

### 2.4 Install Wiki Native

8. Open **AltStore** on the iPhone → **My Apps** → **+** → pick `WikiNative-unsigned.ipa` from Files. (Alternative: AltServer tray icon → **Sideload .ipa…** on the PC, then choose the file.)
9. Wait for the install to finish, then open **Wiki Native** from the home screen. Allow notifications when the app asks — that is how the signing-expiry warnings reach you.

### 2.5 Keeping it alive (refresh)

- Free signatures expire after 7 days; the app then stops opening until refreshed. Refreshing takes seconds and keeps all your data.
- AltStore refreshes automatically in the background when the iPhone and the PC are on the same Wi-Fi and AltServer is running. Leave AltServer running on the PC and this mostly takes care of itself.
- Wiki Native warns you: a banner appears under 48 hours to expiry, with notifications at 48h and 12h. The **Refresh in AltStore** button (banner and Settings → Sideload signing) jumps straight into AltStore.
- AltStore 2.3+ also offers **Remote AltServer**, which can refresh away from your home PC after a one-time setup in AltStore's settings. Worth enabling if the PC is often off or on another network.
- If a refresh is ever missed and the app will not open: open AltStore → My Apps → **Refresh All**. Nothing is lost.

---

## 3. Screen Time checklist

Wiki Native is a normal installed app, so Screen Time can block its install, its refreshes, or its use. Set these once (iOS 27 paths; older iOS uses Settings → Screen Time → Content & Privacy Restrictions → iTunes & App Store Purchases):

1. **Installing Apps must stay Allowed** — Settings → Screen Time → Apps & Websites → Restrictions → Installing Apps → **Allowed**. This matters twice: the first install, and every 7-day refresh, because a refresh is a reinstall. If this is Blocked, AltStore fails with an **InstallProhibited** error.
2. **Always Allowed** — Settings → Screen Time → Always Allowed: add **Wiki Native** and **AltStore**, so Downtime cannot lock reading or block a refresh.
3. **No App Limit** on Wiki Native or AltStore — check Settings → Screen Time → App Limits and remove/raise any limit covering them. AltStore needs to run briefly in the background to refresh.
4. **Background App Refresh on** for AltStore — Settings → General → Background App Refresh → AltStore on (and the master switch on).
5. Web-content restrictions need no changes: Wiki Native makes API calls, it does not browse the web, so Safari/web filtering has nothing to act on.
6. **YouTube and Spotify limits keep counting in their own apps.** Playback always happens in the official YouTube/Spotify apps, so their App Limits, Downtime behavior, and Always Allowed status apply exactly as if you opened them directly. Wiki Native's own Always Allowed entry (item 2) covers browsing and control, not playback time — that is deliberate, so the combined app cannot be used to dodge a YouTube or Spotify limit.

If Screen Time is managed with a passcode you do not hold, the passcode holder needs to make these changes — there is no in-app workaround, by design.

---

## 4. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `InstallProhibited` in AltStore | Screen Time blocks app installs | Set Installing Apps to Allowed (checklist item 1), then retry |
| App stops opening, icon greyed or "unavailable" | 7-day signature expired | AltStore → My Apps → Refresh All (PC awake, AltServer running, same Wi-Fi) |
| No Developer Mode toggle in Settings | No sideloaded app installed yet | Install AltStore first (step 2.3.5); the toggle appears afterward |
| AltServer cannot see the iPhone | Microsoft Store iTunes/iCloud, charge-only cable, or untrusted computer | Reinstall iTunes + iCloud from apple.com, use a data cable, tap Trust, enable Wi-Fi sync |
| "Maximum number of apps" / app slot errors | Free Apple ID allows 3 active sideloaded apps (AltStore counts as one) | Deactivate an unused sideloaded app in AltStore, or use a paid Apple Developer account ($99/year) for 1-year signatures and no 3-app cap |
| Refresh keeps failing | PC asleep/off, AltServer not running, different Wi-Fi networks | Wake the PC, start AltServer, same Wi-Fi; or set up Remote AltServer |
| IPA will not install / "invalid" errors | Wrong file (artifact zip instead of the IPA inside), or an old AltServer on a new iOS beta | Unzip the artifact and install `WikiNative-unsigned.ipa`; update AltServer/AltStore to the latest version before blaming the IPA |
| No expiry notifications | Notifications not allowed for Wiki Native | Settings → Notifications → Wiki Native → Allow; the in-app banner still works without them |
| Articles fail to load on school Wi-Fi | Network filtering of Wikipedia domains | Try cellular or another network; saved offline articles always work |
| YouTube/Spotify key fields empty after a reinstall or move | Keys live in the iOS Keychain, which app-data backups and container copies do not carry | Transfer them with the Settings copy buttons (next section), or re-paste from the Google Cloud / Spotify consoles |
| Deactivate/activate fails with `UninstallProhibited` | Screen Time blocks app deletion, and deactivation uninstalls the app | Screen Time → Content & Privacy Restrictions → iTunes & App Store Purchases → Deleting Apps → Allow, retry, then restore the restriction if wanted |

### Moving keys to a new install

YouTube and Spotify keys and tokens are stored in the iOS Keychain under the app's own access group — deliberately not in the app's data folder. That means app-data backups (AltStore/SideStore deactivation backups, container exports, LiveContainer copies) restore your Library saves and settings but **not** your keys: a fresh install or a LiveContainer copy starts with empty key fields, and secure text fields cannot copy their contents out on their own.

To move keys without retyping them:

1. In the install that has your keys: **Settings → YouTube / Spotify** — each credential field has an eye button (reveal/hide) and a copy button. Tap copy for one field.
2. Switch to the new install, paste into the matching field, and tap **Save YouTube keys** / **Save Spotify keys**.
3. Repeat per field. Two fields restore the essentials (YouTube Data API key, Spotify client ID); the Google OAuth pair is only for subscriptions/playlists, and the Spotify secret only for signed-out browse mode.
4. After the last paste, copy any harmless text to overwrite the clipboard.

Sign-in tokens do not transfer — sign in again in the new install (Spotify may ask you to re-authorize once). If the old install is gone, re-paste the keys from the Google Cloud Console and Spotify dashboard using sections 5 and 6.

---

## 5. YouTube tab setup (free, ~5 minutes)

The YouTube tab uses the official YouTube Data API v3. Until you add a key, the tab shows a setup screen and the Wiki tab is unaffected. Keys and tokens are stored in the iOS Keychain, never in the project files.

### 5.1 API key (search, videos, channels, playlists, comments)

1. Go to [console.cloud.google.com](https://console.cloud.google.com) and create a project (any name, e.g. `WikiNative`).
2. Open **APIs & Services → Library**, search **YouTube Data API v3**, and click **Enable**.
3. Open **APIs & Services → Credentials → Create credentials → API key**. Copy the key.
4. Optional but recommended: click the key and restrict it to **YouTube Data API v3** under API restrictions.
5. In Wiki Native: **Settings → YouTube → YouTube Data API key** → paste → **Save YouTube keys**. (Each credential field has an eye button to reveal the value and a copy button for moving keys between installs — see "Moving keys to a new install" in section 4.)

Quota: a fresh project gets **10,000 units/day**. A search costs **100 units**; video/channel/playlist/comment requests cost **1 unit** each. Wiki Native searches only when you tap search (never as you type), caches responses on disk, and shows today's usage in Settings. If quota runs out, cached results keep working and fresh requests resume the next day (Pacific time). **Settings → Clear YouTube cache** forces refetches at quota cost.

### 5.2 Account sign-in (subscriptions feed, your playlists) — optional

Sign-in uses Google's device-code flow: the app shows a short code, you enter it at **google.com/device** on any device, and no browser ever opens inside Wiki Native. The device flow supports the read-only `youtube.readonly` scope the app requests.

1. In the same Google Cloud project: **APIs & Services → OAuth consent screen** → External → fill in the app name and your email → add your Google account under **Test users** (required while the app is in Testing mode).
2. **Credentials → Create credentials → OAuth client ID** → application type **TVs and Limited Input devices**. Copy the **client ID** and **client secret**.
3. In Wiki Native: **Settings → YouTube** → paste both → **Save YouTube keys** → **Sign in with device code**.
4. On any device, open **google.com/device**, enter the code shown in Settings, and approve. The app polls Google and signs in automatically; the code expires in about 30 minutes.

Notes: Wiki Native never sees your Google password. Sign-out in Settings deletes the tokens from the Keychain. "More from this channel" on video pages uses the channel's uploads playlist (YouTube removed the old related-videos API), which keeps quota cost at 1–2 units.

### 5.3 Playback behavior

Tapping Play starts native in-app playback: Wiki Native resolves direct stream URLs through YouTube's internal player API (trying iOS, Android VR, and TV client profiles in order; HLS first, then progressive, then merged adaptive audio+video) and plays them with AVPlayer — still no web view and no embedded player page. Chapters seek in place, your position is saved every few seconds, and audio continues in the background. The "YouTube app" button hands off to the official app at the current position (`https://www.youtube.com/watch?v=…&t=…s`); if YouTube is not installed, the app warns before opening the link in a browser. Direct-stream playback sits outside YouTube's official embed terms: ads do not play, age-gated or region-locked videos may refuse to resolve (the player then offers the app handoff), and YouTube can change its stream checks over time, which can break resolution until the resolver profiles are updated. In-app viewing does not count against a Screen Time limit on the YouTube app. Watch Later and watch history are stored only on the phone (SwiftData), never synced to your YouTube account.

---

## 6. Spotify tab setup (free, ~5 minutes)

The Spotify tab uses the Spotify Web API for browsing and the Spotify iOS SDK (App Remote) for playback control. Audio always plays in the official Spotify app. Until you add a client ID, the tab shows a setup screen and the rest of the app is unaffected. Keys and tokens live in the iOS Keychain.

### 6.1 Create the Spotify app

1. Go to [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) and log in.
2. **Create app**: name `Wiki Native`, any description. Check **Web API** (and iOS SDK if asked).
3. In the app's settings, add this exact **Redirect URI**: `wikinative://spotify-callback`
4. Copy the **Client ID**. (The client secret is only needed for signed-out browse mode; copy it too if you want that.)
5. In Wiki Native: **Settings → Spotify** → paste → **Save Spotify keys** → **Sign in with Spotify**.

Development-mode note: new Spotify developer apps start in development mode, which is fine for personal use — your own account works immediately. Development mode limits the app to 25 allowlisted users, which does not matter for a sideloaded personal app.

### 6.2 Sign-in and the auth-sheet exception

Spotify sign-in uses OAuth with PKCE through **Apple's system auth sheet** (`ASWebAuthenticationSession`). Plainly: this is the one browser surface in Wiki Native, it exists because Spotify requires a web authorization page, it is presented and sandboxed by iOS (Wiki Native cannot see what you type), and it is used for login only. Everything else in the app — Wikipedia, YouTube, Spotify browsing and control — is native UI with no web view. If that exception is unacceptable, skip sign-in and use browse mode (client ID + secret in Settings) for public search and 30-second previews.

### 6.3 Playback states

- **Spotify app installed + Premium**: full control — play, pause, skip, seek, shuffle, repeat, queue — through App Remote, with the Web API as fallback. The now-playing mini-bar appears above the tab bar.
- **Free account**: App Remote on-demand playback requires Premium (Spotify's rule). Browsing, likes, and 30-second previews still work; playback controls explain themselves instead of failing silently. If your Premium trial converted (first payment was scheduled Dec 13, 2026), full control works; if you cancelled, expect the Free behavior.
- **Spotify app not installed**: the tab says so and links to the App Store; previews still play.
- **No active device**: open Spotify once and play something; Wiki Native can then control it. The Web API fallback needs an active device, App Remote wakes the app itself.
- Playback counts under Spotify's own Screen Time status (see checklist item 6). Backgrounding Wiki Native disconnects App Remote as Spotify's SDK requests; returning reconnects automatically.

---

## Rule34.xxx tab setup

The Rule34 tab uses the Rule34.xxx DAPI JSON endpoint. Add your numeric user ID and API key under Settings → Rule34.xxx; both are stored in the iOS Keychain. Search tags are submitted explicitly and results are displayed in native SwiftUI views. No embedded browser or WebKit view is used.

## 7. Project layout

```
project.yml                  XcodeGen project definition (generates WikiNative.xcodeproj)
.github/workflows/build-ipa.yml   CI: unsigned IPA build
WikiNative/
  WikiNativeApp.swift        App entry, SwiftData container, theme
  Info.plist                 Display name, orientations, AltStore URL scheme
  Models/
    ArticleBlock.swift       Parsed article + native block model (Codable snapshots)
    LibraryModels.swift      SwiftData: Bookmark, HistoryEntry, SavedArticle
    MediaLibraryModels.swift SwiftData: YTWatchLater, YTWatchHistory
    SearchModels.swift       Search + Wikimedia feed models
    YouTubeModels.swift      YouTube view models, chapter parser, Data API wire models
    SpotifyModels.swift      Spotify view models + Web API wire models
    Route.swift              Navigation routes
  Services/
    WikipediaAPI.swift       Action API + Wikimedia feed client (descriptive User-Agent)
    HTMLArticleParser.swift  SwiftSoup HTML → native blocks
    ImageCache.swift         Disk image cache + offline image storage
    ExpiryManager.swift      Provisioning-profile expiry, notifications, AltStore deep link
    SettingsKeys.swift       Settings keys, themes, language presets
    KeychainStore.swift      Keychain wrapper for all API keys and OAuth tokens
    AppRouter.swift          Shared tab selection (setup states → Settings)
    YouTubeAPI.swift         Data API v3 client: disk cache, quota tracking, handoff
    YouTubeStreamResolver.swift  Innertube direct-stream resolution (HLS/progressive/adaptive)
    WikidataAPI.swift        Wikidata search + entity client (labels resolved in batches)
    CommonsAPI.swift         Commons media search, POTD, featured, categories
    YouTubeAuth.swift        Google device-code OAuth (youtube.readonly), token refresh
    SpotifyAuth.swift        Spotify PKCE sign-in (system auth sheet), browse tokens
    SpotifyAPI.swift         Web API client: search, library, player fallback
    SpotifyRemote.swift      App Remote wrapper: connection, player state, commands
    PreviewPlayer.swift      30-second preview playback (AVPlayer)
  Views/
    ContentView.swift        Tabs (Wiki/YouTube/Spotify/Library/Settings) + mini-bar
    HomeView.swift           Wikipedia/Wikidata/Commons source switcher + home feeds
    SearchView.swift         Live suggestions + search results
    ArticleView.swift        Reader: TOC, link routing, save/bookmark/share, Wikidata jump
    BlockView.swift          Native rendering of every block kind
    WikidataViews.swift      Entity search + entity detail (statements, sitelinks, saves)
    CommonsViews.swift       POTD/featured/search grid + file detail (metadata, saves)
    YouTubePlayerView.swift  AVPlayer in-app playback with resume + app fallback
    LibraryView.swift        Saved / Bookmarks / History / Entities / Media / Watch Later / YT History
    SettingsView.swift       Reading, language, YouTube + Spotify keys/sign-in, signing
    CachedImageView.swift    Offline-first image loading
    ExpiryBannerView.swift   Under-48-hours warning banner
    YouTubeHomeView.swift    Search-on-submit, browse entries, video/playlist rows
    YouTubeDetailViews.swift Video (chapters, comments), channel, playlist, subs feed
    SpotifyHomeView.swift    Search, library, connection/Premium states, track rows
    SpotifyDetailViews.swift Playlist, album, artist, liked, queue, now playing
    NowPlayingBar.swift      Spotify mini-bar above the tab bar
```

Dependencies (Swift Package Manager, declared in `project.yml`): SwiftSoup (HTML parsing) and SpotifyiOS (App Remote; the target sets the `-ObjC` linker flag the SDK requires). Everything else is Apple frameworks: SwiftUI, SwiftData, UserNotifications, CryptoKit, AuthenticationServices, AVFoundation, Security.

### Building on a Mac instead (optional)

```sh
brew install xcodegen
xcodegen generate
open WikiNative.xcodeproj
```

Then run on a simulator or your iPhone from Xcode as usual. The GitHub Actions route above needs no Mac and is the supported path for this project.

### Notes and limits

- Tables and infoboxes render as simplified native lists; very wide tables scroll horizontally. Math, maps, and interactive widgets from articles are shown as their text equivalents or omitted — that is the trade for zero web engine.
- Offline saves store the parsed article plus its images in the app sandbox (Documents/SavedImages). They survive signature refreshes and install-over updates; deleting the app deletes them.
- All API requests send `User-Agent: WikiNative/1.0 ...` per Wikimedia API etiquette.
- Article text is CC BY-SA; images retain their individual licenses. The share button shares the article's Wikipedia URL.
- YouTube: no embedded player and no downloads. Browsing uses the official Data API with your own key; playback resolves direct stream URLs through YouTube's internal player API and plays them natively in AVPlayer, with the official-app handoff kept as a fallback. Watch Later/history never leave the phone.
- Spotify: no in-app streaming. Full playback is controlled in the Spotify app via App Remote/Web API; the only audio Wiki Native plays itself is Spotify's official 30-second preview clips. Spotify's developer terms prohibit commercial streaming integrations — this is a personal sideloaded remote, which is the SDK's intended use.
- All media keys and tokens are stored in the iOS Keychain (`com.wikinative.browser`). Nothing secret is in the source, UserDefaults, or this README. Sign-out deletes tokens; deleting the app deletes the Keychain items with it.

### 1.2 (Dec 19, 2026)

- Spotify: migrated to the February 2026 Web API (playlist `items`, unified `/me/library`, search limit 10, artist top-tracks replaced by search). Added the missing `user-follow-read` scope — after updating, tap **Re-authorize Spotify** once so the new permission is granted. Library sections now load independently, and Free accounts open tracks in the Spotify app instead of hitting a Premium error. App Remote Reconnect wakes Spotify via authorize-and-play when it is suspended.
- YouTube: stream resolution now leads with the VISIONOS and IOS_PRODUCER clients (direct URLs, no proof-of-origin token), sends the resolving client's User-Agent to googlevideo, probes each stream before playback, and re-resolves once if playback fails.
- App icon: neon green `>_` on black with retro terminal scanlines. The PNG is generated at build time from `icon-1024.png.b64` (the push route is text-only).
- Settings: every credential field gained an eye (reveal/hide) button and a copy button, so keys can move between installs by paste instead of retyping — secure fields cannot copy out on their own, and Keychain items do not travel with app-data backups.
