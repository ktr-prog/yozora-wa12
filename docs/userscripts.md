# user scripts

yozora runs user scripts in the format of Tampermonkey and Greasemonkey (`.user.js`). it does not run the Tampermonkey extension: that needs the extension api of a browser (`chrome.*`, background pages), which this engine has none of. the scripts are what the extension runs, the manager is the port's own.

## using it

- a link to a `.user.js` file stops at the core, and the interface asks whether to install the script (name, version, number of address rules, what will not work). the page does not open the file as text
- settings > Privacy and security > Tampermonkey: a card with the logo, an accent key that installs the script on the clipboard (read when the key is pressed, not before) and a key that loads one from a file (the files app on ios 8 and newer, the downloads folder through the sheet of the app before that) or from the address of a `.user.js` file
- catalogs: chips under the header ("All", the catalogs of the person, "Catalog" makes one). a second tap on the open catalog renames or deletes it. a script installed while a catalog is open goes into it. the catalogs are names and a script to name map in `Library/YozoraScripts.folders.plist`, beside the library and not in it. deleting a catalog keeps its scripts
- a tap on a script opens its menu: turn on or off, details, move to a catalog, copy the code, delete. the switch on the row and a swipe to delete work too
- the library is `Library/YozoraScripts`, at most 64 scripts of 1 MiB. the same `@name` and `@namespace` give the same script, installing again replaces it and keeps its switch and its values
- scripts run in private tabs too

## what is supported

- metadata: `@name`, `@namespace`, `@version`, `@description`, `@match`, `@include` (globs), `@exclude`, `@exclude-match`, `@run-at` (`document-start`, `document-end`, `document-body` as end, `document-idle` as the default), `@grant`, `@noframes` (read, every script runs in the main frame only)
- `@match` is `<scheme>://<host><path>` with scheme `*`, `http` or `https`, host `*`, `*.suffix` or a name, path a glob over path and query, and `<all_urls>`. `@include` and `@exclude` are globs with `*` and `?`, case ignored. only http and https addresses are matched. a script with no rule runs nowhere
- `GM_getValue`, `GM_setValue`, `GM_deleteValue`, `GM_listValues`, `GM_addStyle`, `GM_log`, `GM_info`, `GM_xmlhttpRequest`, `unsafeWindow` and the promise forms `GM.getValue`, `GM.setValue`, `GM.deleteValue`, `GM.listValues`, `GM.addStyle`, `GM.log`, `GM.info`, `GM.xmlHttpRequest`
- values are kept as JSON text in `<id>.values/`, at most 1000 per script, 256 KiB each, a key of 512 bytes without a line break

## the two worlds

- a script with no `@grant`, or `@grant none`, runs in the world of the page: it sees the variables of the page and has no `GM_*`
- a script with grants runs in a world of its own: it sees the document and `GM_*`, but none of the variables of the page, and the page sees none of its. `unsafeWindow` is the window of that world, not the page's
- an error of a script goes to the console of the page as `[userscript NAME] ...` and does not stop the page or the other scripts

## what is not supported

- `GM_xmlhttpRequest` is an XMLHttpRequest of the page's origin: an address of another origin fails with `onerror`. there is no request that skips the same origin policy
- `@require` and `@resource` are counted and shown at install, and not loaded. `GM_registerMenuCommand`, `GM_notification`, `GM_openInTab`, `GM_download`, `GM_setClipboard`, `GM_getResourceText` and the other grants are not defined: a script that calls one gets a `ReferenceError`. the install card counts them as "will not work"
- `@include` and `@exclude` rules written as `/regular expressions/` are counted and never match
- scripts run in the main frame only, not in frames of a page
- the `.user.js` file is downloaded by the system (`NSURLConnection`): a phone whose root certificates are old may refuse the site

## where it is

- `core/yozora_userscript.c`: the metadata block, the rules, the id. `core/yozora_userscripts.c`: the library on disk and the values. both are portable C99, tested by `tests/test_userscript.c` (`meow build test-userscript`)
- `core/core/YozoraUserscripts.cpp`: reads the library, builds the chunk of each script that fits the address, runs the chunks in the two worlds when the window object of a main frame is made (`dispatchDidClearWindowObjectInWorld` in `YozoraPageClient.cpp`), the natives behind `GM_getValue` and the others, the queue of `.user.js` links
- `app/YZUserscriptsController.m`: the list and the install

## not run on a device

the C parts are tested on the host under asan and ubsan, the javascript of the GM library and of the chunks was run under node with stand-in natives. the core and the interface were compiled for both slices and never run: the world of the scripts, the natives, the run times and the install flow still need a real page.
