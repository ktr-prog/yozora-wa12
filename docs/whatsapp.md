# whatsapp

`wa/` is a second app on the same engine: Yozora WA, for iphones and ipads on ios 12. it opens one page, web.whatsapp.com, and never shows it. the person sees native screens, dark only: the login code, the list of chats, a chat with bubbles and a field to type in. what those screens show is read out of the hidden page, and what the person does there is done in the page. what was read is kept, so the app opens on the chats of the last time, with or without a connection, and the code shows only for a new login.

the app is the engine and its own seven files: none of the interface of the browser, and in the ipa the binary, the bridge, one font, the certificates, the icons (`tools/make_wa_icons.py`) and a dark launch screen.

the reason it works on ios 12 at all is the engine: whatsapp web needs a current browser, and the webkit 2.54.3 of yozora is one. the system webview of ios 12 is too old for it.

## build

```bash
meow build wa-ipa-arm64
```

it needs the same arm64 webcore tree as the browser (`meow build webcore-arm64`, see [build](build.md)) and writes `build/ipa/YozoraWA-arm64.ipa`, signed with `wa/wa.entitlements`. arm64 only: every phone that runs ios 12 is arm64. the binary keeps the ios 7 floor of the arm64 slice, `wa/Info.plist` raises the floor of the app to 12.0.

`meow test wa-bridge` runs `tests/test_wa_bridge.js` under node.

## the parts

- `wa/WAMain.m`: `main`, the jit start, the app delegate, the local notifications. a linked phone starts on the saved chats; the login screen comes only when the page asks for a code and nothing is linked
- `wa/WAStore.m`: `Library/Application Support/WhatsApp` (not in backups): linked or not, the chat list, the messages of every chat that was opened, the pictures of messages, the pictures of chats under the name of the chat
- `wa/WAEngine.m`: the hidden core. 1100 by 1800 points at scale 1, so whatsapp lays out its computer layout (list and chat side by side) and keeps more chat rows in its document. a timer four times a second drains the queues of the core, a second, slower beat reads the page
- `wa/wa-bridge.js`: everything that knows the markup of whatsapp web. the engine sends it with one call after it to `yozora_core_run_script`, which runs it in an isolated world and gives back a json text
- `wa/WALinkController.m`: the login code, drawn from the canvas of the page (or from its `data-ref` with `CIQRCodeGenerator` when the canvas cannot be read), the steps on the phone, a button for a new code when it expired
- `wa/WAChatsController.m`: the chats, with pictures, unread counts, muted and pinned marks, a filter, pull to refresh. scrolling to the end scrolls the side bar of the page for the next rows. the menu copies a diagnostic report (the shape of the page with no text in it) to send when whatsapp changed its markup
- `wa/WAChatController.m`: one chat. the saved messages at once, the live ones when the page has the chat open. text, links, quotes, senders in groups, pictures (taken from the page through a canvas and kept), ticks. other kinds stand as a line (voice message, video, document, location)

## how it does things

- reading: one call, `WA.snapshot`, gives the phase (loading, qr, syncing, ready, unsupported), the code, the rendered chat rows and the messages of the open chat. an answer equal to the last one changes nothing on the screen
- opening a chat: three ways in turn, until one works: the core taps the middle of the row (a real click for the page), script events on the innermost box of the row, the row focused and enter pressed. a row out of the document is scrolled into it first. the chat counts as open when the page marks its row selected (`aria-selected`), its header shows the name, or another chat than the one before came up; the header alone was not enough, its markup changed
- sending: the bridge focuses the field of the page, the core types the text as keyboard input and presses return. a field that still holds the text after that gets a click on the send button. a line break inside a message is `execCommand('insertLineBreak')`
- older messages: pulling past the top scrolls the list of the page to its top, whatsapp loads what came before
- new messages: the unread count of a chat that rose since the last look is a banner while the app is shown and a local notification while it is hidden. the notifications of the page itself are allowed and dropped, so nothing is told twice
- leaving a chat: the escape key is sent to the page, which closes the chat, so messages that come in while the person looks at the list stay unread
- log out: the menu of the page, its log out item and the confirmation, so the phone forgets this device. when the page does not get there the profile is emptied at the next launch

## what is kept

- `Library/WhatsApp`: cookies, local storage and indexeddb of the page, which hold the keys of the linked device. mode 0700
- `Library/Caches/WhatsAppHTTP` and `WhatsAppBytecode`: 48 MB each
- `Library/Application Support/WhatsApp`: the saved chats, messages and pictures of `WAStore`, mode 0700, excluded from backups, emptied by a log out or when the page asks for a new login

## settings without a screen

- `defaults write com.sqmrak.yozora.whatsapp WAUserAgent "..."`: another user agent. the default is safari 18 on a mac, which is what the engine is
- `WAJitOff`: set by itself when a launch died while the jit started, the page then runs in the interpreter. remove it to try the jit again

## limits

- ios lets a hidden app run for a few minutes. the page keeps receiving for that time, then the core holds still until the app is back. there are no push notifications: whatsapp sends those to the phone, not to a linked browser
- the bridge follows the markup of whatsapp web, which changes without notice. when a part stops working, `wa/wa-bridge.js` is the one file to change, and the menu's diagnostic report shows what the page looks like now
- the native screens send text only. pictures, voice messages, calls, statuses, new chats with people who are not in the list, editing and reactions are done in whatsapp on the phone
- sending needs the connection: offline the text stays in the field
- the chat list holds the rows whatsapp has rendered plus those collected while scrolling; the filter searches those, not the whole account
- links of a message open from the text of the bubble; a link that the page opens as a window is closed
- the alerts and menus of ios 12 stay light: dark alerts came with ios 13
- a linked device that is not opened for about two weeks is logged out by whatsapp
- none of this was built or run on a phone when it was written: the first build is the test of the objective-c, the first login the test of the bridge
