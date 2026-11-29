# YozorWA

YozorWA is a WhatsApp client for iphones and ipads on ios 12, made on the WebKit engine of [yozora](https://github.com/sqmrak/yozora). it opens one page, web.whatsapp.com, and never shows it. the person sees native screens, dark only: the login code, the list of chats, a chat with bubbles and a field to type in. what those screens show is read out of the hidden page, and what the person does there is done in the page. what was read is kept, so the app opens on the chats of the last time, with or without a connection, and the code shows only for a new login.

it works on ios 12 because of the engine: whatsapp web needs a current browser, and the webkit 2.54.3 of yozora is one. the system webview of ios 12 is too old for it.

## build

```bash
meow build          # build/ipa/YozorWA-arm64.ipa
meow test           # the bridge against a document without whatsapp, needs node
```

`.github/workflows/wa-ipa.yml` builds the ipa on a github runner on every push to main: meow and its theos toolchain and sdks (ios 6.1 for armv7, the patched 16.5 for arm64), a current llvm, then `meow build`. the engine trees are cached between runs, so a change of `wa/` builds in minutes; a change of `core/` builds WebKit again (about 50 minutes). the run prints what fills the binary and the ipa.

arm64 only: every phone that runs ios 12 is arm64. the binary keeps the ios 7 floor of the arm64 slice, `wa/Info.plist` raises the floor of the app to 12.0.

## the repository

- `wa/`: the app. its objective-c, `wa-bridge.js`, `Info.plist`, the entitlements, the icons (`tools/make_wa_icons.py`), the dark launch screen, one latin font (a subset of noto sans: the hidden page needs a font to lay out its text, nobody sees it), the certificates the engine trusts
- `core/`: the engine of yozora, its patches of WebKit and the descriptions of the archives it is built from
- `scripts/`: the dependency and WebKit builds meow runs as steps
- `tests/`, `tools/`: the files the cmake of the engine names (its probes), the test of the bridge and the icon script
- `meow.toml`: the steps of the engine, then the target, check and ipa of the app

## the parts

- `wa/WAMain.m`: `main`, the jit start, the app delegate, the local notifications. a linked phone starts on the saved chats; the login screen comes only while nothing is linked
- `wa/WAEngine.m`: the hidden core. 1100 by 1800 points at scale 1, so whatsapp lays out its computer layout (list and chat side by side) and keeps more chat rows in its document. a timer four times a second drains the queues of the core, a second, slower beat reads the page
- `wa/WAStore.m`: `Documents/Chats`: linked or not, the chat list, the messages of every chat that was opened, the pictures of messages, the pictures of chats under the name of the chat
- `wa/wa-bridge.js`: everything that knows the markup of whatsapp web. the engine sends it with one call after it to `yozora_core_run_script`, which runs it in an isolated world and gives back a json text
- `wa/WALinkController.m`: the login code, drawn from the canvas of the page (or from its `data-ref` with `CIQRCodeGenerator` when the canvas cannot be read), the steps on the phone, a button for a new code when it expired
- `wa/WAChatsController.m`: the chats, with pictures, unread counts, muted and pinned marks, a filter, pull to refresh. scrolling to the end scrolls the side bar of the page for the next rows. the menu copies a diagnostic report (the shape of the page with no text in it) for when whatsapp changed its markup
- `wa/WAChatController.m`: one chat. the saved messages at once, the live ones when the page has the chat open. text, links, quotes, senders in groups, pictures (taken from the page through a canvas and kept), ticks. other kinds stand as a line (voice message, video, document, location)
- `wa/WATheme.m`: the colors of whatsapp's dark theme

## how it does things

- reading: one call, `WA.snapshot`, gives the phase (loading, qr, syncing, ready, unsupported), the code, the rendered chat rows and the messages of the open chat. an answer equal to the last one changes nothing on the screen
- linked: from the moment the code is scanned (the page starts syncing) the phone counts as linked and the chat screens come up. it stops counting as linked after a log out, or when the page shows a code three answers in a row, which is whatsapp ending the link; the saved chats of that account go then
- opening a chat: three ways in turn, until one works: the core taps the middle of the row (a real click for the page), script events on the innermost box of the row, the row focused and enter pressed. a row out of the document is scrolled into it first. the chat counts as open when the page marks its row selected (`aria-selected`), its header shows the name, or another chat than the one before came up
- the messages of a chat: the boxes with a `data-id` (true_ for own messages), else the classes `message-in` and `message-out`, else the copy lines (`data-pre-plain-text`) climbed up to their row. icons are read from `data-icon` and from the `title` of their svg (the newer markup: `ic-more-vert`, `msg-dblcheck`), and svg titles never count as text
- sending: the bridge focuses the field of the page, the core types the text as keyboard input and presses return. a field that still holds the text after that gets a click on the send button. a line break inside a message is `execCommand('insertLineBreak')`
- older messages: pulling past the top scrolls the list of the page to its top, whatsapp loads what came before
- new messages: the unread count of a chat that rose since the last look is a banner while the app is shown and a local notification while it is hidden. the notifications of the page itself are allowed and dropped, so nothing is told twice
- leaving a chat: the escape key is sent to the page, which closes the chat, so messages that come in while the person looks at the list stay unread
- log out: the menu of the page, its log out item and the confirmation, so the phone forgets this device. when the page does not get there the profile is emptied at the next launch

## the folder of the app

the Files app (On My iPhone, YozorWA) and the file sharing of itunes show the documents of the app. ios shows an app its own folder only, not the file system of the phone.

- `Profile`: cookies, local storage and indexeddb of the page, which hold the keys of the linked device. whoever copies this folder can read the account until the device is removed under linked devices on the phone. excluded from backups
- `Chats`: the saved chats, messages and pictures of `WAStore`. excluded from backups, emptied by a log out
- `Downloads`: files the page saves
- `Library/Caches/WhatsAppHTTP` and `WhatsAppBytecode` (not shown): 48 MB each, the system may empty them

an older version kept the profile in `Library/WhatsApp` and the store in `Library/Application Support/WhatsApp`; both move to the documents once, the login stays.

## settings without a screen

- `defaults write com.sqmrak.yozora.whatsapp WAUserAgent "..."`: another user agent. the default is safari 18 on a mac, which is what the engine is
- `WAJitOff`: set by itself when a launch died while the jit started, the page then runs in the interpreter. remove it to try the jit again

## limits

- ios lets a hidden app run for a few minutes. the page keeps receiving for that time, then the core holds still until the app is back. there are no push notifications: whatsapp sends those to the phone, not to a linked browser
- the bridge follows the markup of whatsapp web, which changes without notice. when a part stops working, `wa/wa-bridge.js` is the one file to change; the diagnostic report of the menu (taken with a chat open) shows what the page looks like now
- the native screens send text only. pictures, voice messages, calls, statuses, new chats with people who are not in the list, editing and reactions are done in whatsapp on the phone
- sending needs the connection: offline the text stays in the field
- the chat list holds the rows whatsapp has rendered plus those collected while scrolling; the filter searches those, not the whole account
- links of a message open from the text of the bubble; a link that the page opens as a window is closed
- the alerts and menus of ios 12 stay light: dark alerts came with ios 13
- a linked device that is not opened for about two weeks is logged out by whatsapp
- the size: nearly all of the ipa is the engine (WebKit, JavaScriptCore, skia, icu with all of its data). the app's own files are a few hundred kilobytes
