# YozorWA

YozorWA is WhatsApp for iphones and ipads on ios 12: web.whatsapp.com itself, full screen, on the WebKit engine of [yozora](https://github.com/sqmrak/yozora), fitted to a phone. there are no screens of its own that copy whatsapp: what is on the screen is the page, so it keeps working the way whatsapp web works when whatsapp changes it. the app changes how the page is laid out and keeps everything it can, so it starts like an app.

it works on ios 12 because of the engine: whatsapp web needs a current browser, and the webkit 2.54.3 of yozora is one. the system webview of ios 12 is too old for it.

## what it does to the page

`wa/whatsapp-phone.user.js` is a user script in the Tampermonkey format. the app installs it at every start into the user script library of the engine (`Library/Userscripts`), and the engine runs it in the page before the scripts of whatsapp.

- one column: the chat list, or the open chat. on a computer whatsapp shows them side by side; the script finds the columns by the ids whatsapp keeps (`#app`, `#side`, `#main`) and by where the boxes stand, never by class names, and marks them `data-yz="row" | "side" | "main" | "rail" | "extra"` for its style
- a back button at the left of the header of a chat, and a swipe from the left edge of the screen: escape, which closes a chat in whatsapp, or the menu of the chat and its close item
- the panels whatsapp opens beside a chat (contact info, search in the chat, starred messages) cover the screen
- minimum widths of a computer window go, the viewport is the phone's, no zoom
- the style is a constructed style sheet (`adoptedStyleSheets`), which the content security policy of the page does not stop
- hidden or shown: while the app is in the background the page reads `document.hidden` as true, so whatsapp sends its notifications and leaves new messages unread
- dark: the engine reports the dark appearance and whatsapp follows the system theme by default
- no scroll bars, rows drawn while out of sight (`content-visibility` off), the page itself never scrolls (a focused field does not push the header of a chat away), the keyboard only for a touch on the field (whatsapp focuses it when a chat opens)
- fonts: whatsapp's own, from the cache like the rest of the page. Noto Sans in `wa/fonts` is the font the engine needs of its own
- its own login page is drawn out of sight: the login screen of the app replaces it
- the pictures the person sees in a chat go to `Documents/Pictures` once each (a digest of each is remembered): whatsapp makes a blob address for every picture it decrypts, the script sends jpeg and png over 40 KB to the download script. stickers stay out
- downloads: whatsapp saves a picture, a video or a document as a link with a `blob:` address, which the engine cannot download. the script fetches the blob and posts it to `wa/whatsapp-downloads.user.js`, which runs in the world of the user scripts and keeps it as base64 values of the engine's user script storage (`dl:<token>:<n>`, then `dl:<token>:done`). the app reads them, writes `Documents/Downloads/<name>` (Files, YozorWA, Downloads) and deletes them

when whatsapp changes its markup, the user script is the one file to look at.

## what is kept, and how it starts

- the profile (`Documents/Profile`): cookies, local storage and indexeddb, where whatsapp keeps the keys of the linked device and the chats it has synced. the app opens linked; the code shows only when whatsapp asks for a new login
- the http cache and the bytecode cache of javascriptcore in `Library/Caches`: the scripts, styles, fonts and pictures of whatsapp come from the disk after the first start, and its scripts are not compiled again
- the last screen: when the app is left, a picture of the screen goes to `Library/Caches/last-screen.jpg`. the next start shows it at once and fades it out as soon as the page has its chats or its code (30 seconds at most)
- the start: the address of whatsapp web through the engine, with `yozora_set_cache_first(1)`: in that mode the http cache keeps every answer of the site (whatever its cache headers say) and gives scripts, styles, fonts, pictures and the wasm of whatsapp from the disk however old, the network only for what is not stored. the document itself (the root path) comes from the server while there is a network, so a new version of whatsapp comes; offline it comes from the disk too. the profile holds the login and the synced chats, so the page is up from the disk and whatsapp then connects and brings what is new. one start with a network fills the cache
- the jit: whatsapp web runs its crypto and media in webassembly, which the engine turns on only with the jit. the app asks for it at each launch (a launch that dies while javascriptcore starts turns it off until the next build) and logs its state in `Documents/Logs/YozorWA.log`. whether ios gives the jit depends on how the app is installed (trollstore and a debugger allow it)
- the http cache holds 512 MB, a response up to 24 MB and 64 MB waiting for the disk (4 and 4 in the engine of yozora: whatsapp's script bundles and the burst of its start did not fit, so offline it had its html and not its code), the bytecode cache 192 MB
- offline, `yozora_set_offline(1)` (an addition of this repository to the engine, `YozoraLoaderStrategy.cpp`, like `yozora_set_cache_first`) makes every load that may use the cache take the stored copy however old, and fail at once without one: whatsapp boots from the disk instead of waiting for a network that is not there. the app watches the network every two seconds and sets it back
- `Documents/Logs/YozorWA.log`: what the page writes to its console and what the app does (loads, offline, saved files), for a report

## the app

- the login: while the page shows its code, `wa/WALinkController.m` lies over it: the code drawn large on white (from the canvas of the page, or from its `data-ref` with `CIQRCodeGenerator`), the steps on the phone, a new code when it expired. it goes when the chats are there
- no status bar, from the launch on

- `wa/WAMain.m`: `main`, the jit start, the app delegate. the theme of the sheets that come from yozora is set dark
- `wa/WAEngine.m`: the core, its caches and profile, the user script, the queues: notifications (allowed; posted as local notifications while the app is hidden), windows that links of messages open (their address goes to safari), links to other apps (tel:, mailto:), the unread count of the title ("(3) WhatsApp") on the badge of the icon, hidden and shown, the time a hidden app gets
- `wa/WAWebController.m`: the page view of yozora edge to edge between the status bar and the home indicator or the keyboard, the core sized to it; lists of a select, files to attach (photos, the files app), dates and colors with the sheets of yozora; voice messages and videos with its media players; the launch picture; the edge swipe
- `app/`: the 18 files of the browser of yozora the page view, the players and the sheets need. dead strip leaves what is not called
- `wa/Info.plist`, `wa/wa.entitlements`, `wa/icons` (`tools/make_wa_icons.py`), `wa/LaunchScreen.storyboardc` (dark), `wa/fonts` (latin noto sans: the page brings its own fonts, the engine wants one of its own), `wa/ca-bundle.crt`

## build

```bash
meow build          # build/ipa/YozorWA-arm64.ipa
meow test           # the user script on a small page shaped like whatsapp web, needs node
```

`.github/workflows/wa-ipa.yml` builds on every push to main and prints what fills the binary. the engine trees are cached between runs: a change of `wa/`, `app/` or `tests/` builds in minutes, a change of `core/` or `scripts/` builds WebKit again.

`core/Core.cmake` names a target `Yozora` that is never compiled: cmake computes the link line of the app from it (`scripts/export_link_line.py`). it lists two files of the core that stay, cmake only checks that they exist.

## the folder of the app

the Files app (On My iPhone, YozorWA) shows `Documents`: `Profile` (whoever copies it can read the account until the device is removed under linked devices on the phone; not in backups) and `Downloads` (what the page saves). ios shows an app its own folder only.

## settings without a screen

- `defaults write com.sqmrak.yozora.whatsapp WAUserAgent "..."`: another user agent. the default is safari 18 on a mac, which is what the engine is
- `WAJitOff`: set by itself when a launch died while the jit started. remove it to try the jit again

## limits

- ios lets a hidden app run for a few minutes; then the page holds still until the app is back. there are no push notifications: whatsapp sends those to the phone, not to a linked browser
- a voice message is recorded only if the engine gives the page a microphone; calls are not offered by whatsapp web in safari
- a linked device that is not opened for about two weeks is logged out by whatsapp
- the size: nearly all of the ipa is the engine. in the build of 30 november 2026 the binary held 120 MB before packing: WebCore 42, the data of icu 33, JavaScriptCore 27, the rest under 4 each
