# reader mode and saved pages

## reader mode

menu > Reader mode shows the article of the page as a page of its own: the title, the site and the author, the reading time, the text and its pictures, in the theme, the accent and the text size of the app. the article is found by Readability (Mozilla's, Apache 2.0, `core/core/yozora_readability.js`, unchanged, see `app/NOTICE-Readability.txt`), which runs on a copy of the page in an isolated world of the core. the result is loaded with `yozora_core_load_html` as a document that has the address of the page, without scripts and without the styles of the site, so no policy of the site's own (a content security policy) reaches it.

- a page with no article says so in a banner and stays as it is. a page of less than about 200 characters of text, a list of links, a web app and a search page usually have none
- leaving reader mode is a reload of the page. the page in reader mode is a history entry like another one, going back to it loads the page itself from the net
- reader mode is on for the private session as well, it writes nothing

## saved pages

menu > Save page keeps the page whole as one html file: the text of the page with the pictures, the style sheets and what those pull in (fonts, backgrounds, `@import`) put inside as `data:` addresses. the menu's Saved pages lists them, newest first, a tap shows the page again without the network, swipe deletes.

- the resources are not fetched again. the memory cache of the core holds what the page loaded (`CachedResourceLoader`), the script takes the bytes from there (`__yzTools.cached` in `core/core/YozoraPageTools.cpp`), so a picture that needed a cookie or a referer is saved as the page showed it. what the cache no longer holds, what is over the budget and what is not http stays an address on the net, the saved page then shows it only while the network does
- how much goes inside depends on the memory of the phone: 40 MB from 1.5 GB, 16 MB from 700 MB, 6 MB below that. one resource is at most 6 MB
- scripts, frames, plug-ins, `noscript`, audio and the sources of video are left out, event attributes are taken off, links are made absolute so a tap goes to the live page. a page that builds itself with scripts is saved as it stood on the screen. fields the person typed in are not kept
- a saved page is shown with the address of the page, so reload loads the live page. the title bar says "Saved copy from <date>" when it is opened
- the library is `Library/YozoraSavedPages`: at most 200 pages, 768 MB in all, 96 MB for a page (`core/yozora_pagesave.h`). a page is `<id>.html` and `<id>.meta` (the address, the title, the time and the size on four lines)
- the private session offers neither saving nor the list, a saved page is a file that stays

## where it is

- `core/yozora_pagesave.c`: base 64, the library on disk. portable C99, tested by `tests/test_pagesave.c` (`meow build test-pagesave`) under asan and ubsan
- `core/core/yozora_reader.js` and `core/core/yozora_snapshot.js`: the two scripts, tested against a real DOM (jsdom) with the natives stood in for by `tests/test_pagetools.js` (needs `npm install jsdom`, skipped when it is missing)
- `core/core/YozoraPageTools.cpp`: the world of the tools, the natives, `yozora_core_reader_page` and `yozora_core_page_snapshot`. `yozora_core_load_html` is in `yozora_core.cpp` next to `yozora_core_load`
- `app/YZSavedPagesController.m` and the menu items of `YZBrowserController.m`

## not run on a device

the C library and the two scripts are tested on the host, the core and the interface compile for both slices and were never run. what a phone still has to show: that Readability runs in the isolated world, that the memory cache answers `cachedResource` for what the page loaded, that a page given as text loads with the address of the page, and what a long page costs in memory (the page is built in memory as a script string, copied to a malloc'd text and written, up to three times its size).
