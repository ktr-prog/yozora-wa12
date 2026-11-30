// ==UserScript==
// @name         YozorWA phone layout
// @namespace    yozorwa
// @version      1
// @description  web.whatsapp.com as a phone app: one column, the list or the open chat, a back button, dark
// @match        https://web.whatsapp.com/*
// @run-at       document-start
// @grant        none
// @noframes
// ==/UserScript==

// the app installs this file at every launch (WAEngine.m). it runs in the page, before the scripts of whatsapp.
// it does not know whatsapp's class names, which change with every release: it finds the columns by the few ids
// whatsapp keeps (#app, #side, #main) and by where boxes stand, and marks them with data-yz attributes the style
// below works on:
//   data-yz="row"   the box that holds the columns side by side
//   data-yz="side"  the column of the chat list (#side and its drawers: new chat, settings, profile)
//   data-yz="main"  the column of the open chat (#main), or the picture whatsapp shows when none is open
//   data-yz="rail"  the narrow bar of icons at the left (chats, status, channels, communities, settings)
//   data-yz="extra" a panel right of the chat (contact info, search in the chat, starred messages)
// <html> carries data-yz-chat while a chat is open, data-yz-hidden="1" while the app is in the background
(function () {
    'use strict';
    if (window.__yozorwa)
        return;
    window.__yozorwa = true;
    var root = document.documentElement;

    // the app is hidden: whatsapp then sends its notifications and leaves new messages unread. the app sets the
    // attribute and sends visibilitychange (WAEngine.m, setHidden:)
    var hidden = function () { return root.getAttribute('data-yz-hidden') === '1'; };
    try {
        Object.defineProperty(Document.prototype, 'hidden', { configurable: true, get: function () { return hidden(); } });
        Object.defineProperty(Document.prototype, 'visibilityState', { configurable: true, get: function () { return hidden() ? 'hidden' : 'visible'; } });
        var hasFocus = Document.prototype.hasFocus;
        Document.prototype.hasFocus = function () { return !hidden() && hasFocus.call(this); };
    } catch (e) {}

    var CSS = [
        // nothing wider than the phone: whatsapp sets minimum widths for a computer window
        'html, body, #app { min-width: 0 !important; max-width: 100vw !important; overflow: hidden !important; }',
        'html, body { -webkit-tap-highlight-color: transparent; -webkit-text-size-adjust: 100%; overscroll-behavior: none; background: #111b21; }',
        // the page itself never scrolls: a focused field must not push the header of the chat off the top
        'html, body { position: fixed !important; left: 0 !important; top: 0 !important; right: 0 !important; bottom: 0 !important; height: 100% !important; }',
        // rows are drawn even while they are out of sight: content-visibility skipped them, and they came in empty while
        // the list moved
        '#side *, #main *, [data-yz] { content-visibility: visible !important; }',
        // whatsapp's own login page stays drawn (the app reads its code) but out of sight: the app shows its own
        'html[data-yz-landing] #app { opacity: 0 !important; pointer-events: none !important; }',
        '[data-yz="row"] { display: flex !important; flex-direction: row !important; width: 100vw !important; max-width: 100vw !important; min-width: 0 !important;',
        '  left: 0 !important; top: 0 !important; margin: 0 !important; height: 100% !important; max-height: none !important; border-radius: 0 !important; box-shadow: none !important; }',
        '[data-yz="row"] > * { flex: none !important; }',
        '[data-yz="side"], [data-yz="main"] { flex: 1 1 0 !important; width: auto !important; max-width: none !important; min-width: 0 !important; }',
        '[data-yz="side"] > *, [data-yz="main"] > * { max-width: none !important; min-width: 0 !important; }',
        // one column: the list, or the chat when one is open
        'html[data-yz-chat] [data-yz="side"], html[data-yz-chat] [data-yz="rail"] { display: none !important; }',
        'html:not([data-yz-chat]) [data-yz="main"], html:not([data-yz-chat]) [data-yz="extra"] { display: none !important; }',
        // a panel beside the chat covers the screen, it has its own close button
        'html[data-yz-chat] [data-yz="extra"] { position: fixed !important; left: 0 !important; top: 0 !important; width: 100vw !important; height: 100% !important;',
        '  max-width: none !important; min-width: 0 !important; z-index: 40 !important; }',
        // room for the back button at the left of the header of the chat
        'html[data-yz-chat] #main header { padding-left: 44px !important; }',
        '#yz-back { position: fixed; left: 0; top: 0; width: 44px; height: 60px; z-index: 30; display: none; align-items: center; justify-content: center;',
        '  border: 0; margin: 0; padding: 0; background: transparent; color: #aebac1; -webkit-appearance: none; }',
        'html[data-yz-chat] #yz-back { display: flex; }',
        'html:has([data-yz="extra"]) #yz-back { display: none; }',
        '#yz-back svg { width: 24px; height: 24px; }',
        // the system font of the phone, which the app copies for the engine (san francisco, named as ios 12 to 14 name it),
        // then the Noto Sans the app brings: fonts in memory from the start, no web fonts to fetch and decode
        'body, input, textarea, button, select, [contenteditable], [role="textbox"] { font-family: ".SF UI Text", "SF UI Text", ".SF UI Display", ".SF UI", "SF Pro Text", ".SF Pro Text", "SF Pro", "Noto Sans", sans-serif !important; }',
        // no scroll bars: the list and the chat scroll under the finger like the lists of ios
        '::-webkit-scrollbar { display: none !important; width: 0 !important; height: 0 !important; background: transparent !important; }',
        '* { scrollbar-width: none !important; }',
        // the offers of the desktop apps have no place on a phone
        'a[href*="whatsapp.com/download"], a[href*="apps.apple.com"], a[href*="apps.microsoft.com"] { display: none !important; }'
    ].join('\n');

    // a constructed sheet: the content security policy of the page does not apply to it, a <style> could be refused.
    // the element is the fallback for an engine without constructed sheets
    var sheet = null;
    function addStyle() {
        try {
            if (!sheet) {
                sheet = new CSSStyleSheet();
                sheet.replaceSync(CSS);
            }
            var sheets = document.adoptedStyleSheets;
            if (sheets.indexOf(sheet) < 0)
                document.adoptedStyleSheets = sheets.concat([sheet]);
            return;
        } catch (e) {}
        if (document.getElementById('yz-style'))
            return;
        var style = document.createElement('style');
        style.id = 'yz-style';
        style.textContent = CSS;
        (document.head || root).appendChild(style);
    }

    function viewport() {
        var meta = document.querySelector('meta[name="viewport"]');
        var want = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
        if (!meta) {
            if (!document.head)
                return;
            meta = document.createElement('meta');
            meta.name = 'viewport';
            document.head.appendChild(meta);
        }
        if (meta.content !== want)
            meta.content = want;
    }

    function mark(element, name) {
        if (element && element.getAttribute('data-yz') !== name)
            element.setAttribute('data-yz', name);
    }

    function significant(element) {
        var tag = element.tagName;
        return tag !== 'STYLE' && tag !== 'SCRIPT' && tag !== 'TEMPLATE';
    }

    // the columns, found once and kept while whatsapp keeps their boxes
    var found = { row: null, side: null };

    function findRow(side) {
        // the first box around #side whose parent holds another box beside it: that parent is the row
        var sideRect = side.getBoundingClientRect();
        for (var column = side; column && column.parentElement && column.parentElement !== document.body; column = column.parentElement) {
            var parent = column.parentElement;
            var children = Array.prototype.filter.call(parent.children, significant);
            if (children.length < 2)
                continue;
            for (var i = 0; i < children.length; ++i) {
                var other = children[i];
                if (other === column)
                    continue;
                var rect = other.getBoundingClientRect();
                if (rect.width > 40 && rect.height > 100 && rect.left >= sideRect.right - 2)
                    return { row: parent, side: column };
            }
        }
        return null;
    }

    function markRail(row, side) {
        var sideLeft = side.getBoundingClientRect().left;
        for (var box = row; box && box !== document.body; box = box.parentElement) {
            var parent = box.parentElement;
            if (!parent)
                break;
            for (var i = 0; i < parent.children.length; ++i) {
                var candidate = parent.children[i];
                if (candidate === box || !significant(candidate))
                    continue;
                var rect = candidate.getBoundingClientRect();
                if (rect.width > 0 && rect.width < 120 && rect.height > window.innerHeight * 0.5 && rect.right <= sideLeft + 2) {
                    mark(candidate, 'rail');
                    return;
                }
            }
        }
        // the rail inside the row, left of the list
        Array.prototype.forEach.call(row.children, function (child) {
            if (child !== side && significant(child) && child.getBoundingClientRect().right <= sideLeft + 2 && child.getBoundingClientRect().width < 120)
                mark(child, 'rail');
        });
    }

    function layout() {
        addStyle();
        viewport();
        var side = document.getElementById('side');
        var main = document.getElementById('main');
        if (main) {
            if (!root.hasAttribute('data-yz-chat'))
                root.setAttribute('data-yz-chat', '');
        } else if (root.hasAttribute('data-yz-chat'))
            root.removeAttribute('data-yz-chat');
        if (!side) {
            // the login page: its code is there, or the button for a new one
            var landing = !!(document.querySelector('[data-ref]') || document.querySelector('canvas[aria-label]'));
            if (landing !== root.hasAttribute('data-yz-landing')) {
                if (landing)
                    root.setAttribute('data-yz-landing', '');
                else
                    root.removeAttribute('data-yz-landing');
            }
            return;
        }
        if (root.hasAttribute('data-yz-landing'))
            root.removeAttribute('data-yz-landing');
        if (!found.row || !found.row.isConnected || !found.side.contains(side)) {
            var columns = findRow(side);
            if (!columns)
                return;
            found = columns;
            // a minimum width anywhere above the row keeps the page wider than the phone
            for (var box = columns.row; box && box !== document.documentElement; box = box.parentElement) {
                box.style.setProperty('min-width', '0', 'important');
                box.style.setProperty('max-width', '100vw', 'important');
            }
            markRail(columns.row, columns.side);
        }
        mark(found.row, 'row');
        mark(found.side, 'side');
        var mainColumn = null;
        Array.prototype.forEach.call(found.row.children, function (child) {
            if (child === found.side || !significant(child) || child.getAttribute('data-yz') === 'rail')
                return;
            if (main && child.contains(main)) {
                mark(child, 'main');
                mainColumn = child;
            }
        });
        // the column after the list holds the chat or whatsapp's picture; what comes after it is an extra panel
        Array.prototype.forEach.call(found.row.children, function (child) {
            if (child === found.side || !significant(child) || child === mainColumn || child.getAttribute('data-yz') === 'rail')
                return;
            if (!mainColumn) {
                mainColumn = child;
                mark(child, 'main');
            } else
                mark(child, 'extra');
        });
        placeBack();
    }

    var backButton = null;

    // the button stands at the top left over the header of the chat; the style shows it while a chat is open and
    // hides it under a panel. nothing is measured here: this runs while the lists scroll
    function placeBack() {
        if (!document.body)
            return;
        if (!backButton) {
            backButton = document.createElement('button');
            backButton.id = 'yz-back';
            backButton.setAttribute('aria-label', 'Back');
            // made from elements: the page may enforce trusted types, which refuse markup in innerHTML
            var svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
            svg.setAttribute('viewBox', '0 0 24 24');
            var path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
            path.setAttribute('fill', 'currentColor');
            path.setAttribute('d', 'M15.4 4.6a1 1 0 0 1 0 1.4L9.4 12l6 6a1 1 0 1 1-1.4 1.4l-6.7-6.7a1 1 0 0 1 0-1.4l6.7-6.7a1 1 0 0 1 1.4 0z');
            svg.appendChild(path);
            backButton.appendChild(svg);
            backButton.addEventListener('click', function (event) {
                event.preventDefault();
                event.stopPropagation();
                back();
            }, true);
        }
        if (!backButton.isConnected)
            document.body.appendChild(backButton);
    }

    function key(name) {
        var target = document.activeElement || document.body;
        ['keydown', 'keyup'].forEach(function (type) {
            target.dispatchEvent(new KeyboardEvent(type, { key: name, code: name, keyCode: name === 'Escape' ? 27 : 0, which: name === 'Escape' ? 27 : 0, bubbles: true, cancelable: true }));
        });
    }

    var CLOSE = /^(close chat|chat schließen|chat schliessen|cerrar chat|fermer la discussion|chiudi chat|fechar conversa|закрыть чат|sohbeti kapat|zamknij czat|chat sluiten)$/i;

    // back to the list: escape, which closes the chat on a computer; when the chat stays, the menu of its header and
    // its close item
    function back() {
        if (!document.getElementById('main'))
            return;
        key('Escape');
        setTimeout(function () {
            var main = document.getElementById('main');
            if (!main)
                return;
            var header = main.querySelector('header');
            var buttons = header ? header.querySelectorAll('[role="button"], button') : [];
            var menu = buttons.length ? buttons[buttons.length - 1] : null;
            if (!menu)
                return;
            menu.click();
            setTimeout(function () {
                var items = document.querySelectorAll('[role="application"] li, [role="menu"] [role="button"], [role="menuitem"], li[role="button"]');
                for (var i = 0; i < items.length; ++i) {
                    if (CLOSE.test((items[i].textContent || '').trim())) {
                        items[i].click();
                        return;
                    }
                }
                key('Escape');
            }, 250);
        }, 250);
    }
    window.__yozorwaBack = back;

    // a download of a picture, a video or a document: whatsapp gives a link with a blob: address (or data:) a download
    // attribute and clicks it, which the engine cannot save. the file goes to the other user script of the app
    // (whatsapp-downloads.user.js) as a message with the blob; it hands it to the app, which writes Documents/Downloads
    function handOver(anchor) {
        var href = anchor.href || '';
        if (!anchor.hasAttribute || !anchor.hasAttribute('download') || !/^(blob|data):/.test(href))
            return false;
        var name = anchor.getAttribute('download') || '';
        fetch(href).then(function (response) { return response.blob(); }).then(function (blob) {
            window.postMessage({ yozorwaDownload: true, name: name, blob: blob }, '*');
        }).catch(function () {});
        return true;
    }
    try {
        var click = HTMLAnchorElement.prototype.click;
        HTMLAnchorElement.prototype.click = function () {
            if (handOver(this))
                return;
            return click.apply(this, arguments);
        };
        var dispatch = HTMLAnchorElement.prototype.dispatchEvent || EventTarget.prototype.dispatchEvent;
        HTMLAnchorElement.prototype.dispatchEvent = function (event) {
            if (event && event.type === 'click' && handOver(this))
                return false;
            return dispatch.apply(this, arguments);
        };
    } catch (e) {}
    document.addEventListener('click', function (event) {
        var anchor = event.target && event.target.closest ? event.target.closest('a[download]') : null;
        if (anchor && handOver(anchor))
            event.preventDefault();
    }, true);

    // the keyboard comes when the person touches the field, not when whatsapp focuses it on its own (it does on opening a
    // chat): a focus inside the footer of the chat with no touch there just before is taken back
    var lastFooterTouch = 0;
    document.addEventListener('touchstart', function (event) {
        var target = event.target;
        if (target && target.closest && target.closest('#main footer'))
            lastFooterTouch = Date.now();
    }, true);
    document.addEventListener('mousedown', function (event) {
        var target = event.target;
        if (target && target.closest && target.closest('#main footer'))
            lastFooterTouch = Date.now();
    }, true);
    document.addEventListener('focusin', function (event) {
        var target = event.target;
        if (!target || !target.closest || !target.closest('#main footer') || Date.now() - lastFooterTouch < 1500)
            return;
        setTimeout(function () {
            if (document.activeElement === target && Date.now() - lastFooterTouch >= 1500)
                target.blur();
        }, 0);
    }, true);
    // and nothing scrolls the page itself
    window.addEventListener('scroll', function () {
        if (window.scrollX || window.scrollY)
            window.scrollTo(0, 0);
    }, true);

    // the pictures the person sees in a chat go to Files, like the photos the app of whatsapp keeps: whatsapp decrypts
    // a picture into a blob and makes an address for it to show it. stickers (webp) and small pictures stay out, each
    // picture once (a digest of its bytes is remembered)
    var savedDigests = null;
    function rememberSaved() {
        if (!savedDigests) {
            try { savedDigests = JSON.parse(localStorage.getItem('yozorwa-saved') || '[]'); } catch (e) { savedDigests = []; }
        }
        return savedDigests;
    }
    function savePicture(blob) {
        if (!crypto || !crypto.subtle)
            return;
        blob.arrayBuffer().then(function (bytes) {
            return crypto.subtle.digest('SHA-1', bytes);
        }).then(function (digest) {
            var hex = Array.prototype.map.call(new Uint8Array(digest), function (b) { return ('0' + b.toString(16)).slice(-2); }).join('');
            var saved = rememberSaved();
            if (saved.indexOf(hex) >= 0)
                return;
            saved.push(hex);
            if (saved.length > 5000)
                saved.splice(0, saved.length - 5000);
            try { localStorage.setItem('yozorwa-saved', JSON.stringify(saved)); } catch (e) {}
            var stamp = new Date().toISOString().replace(/[:T]/g, '-').slice(0, 19);
            var extension = blob.type === 'image/png' ? 'png' : 'jpg';
            window.postMessage({ yozorwaDownload: true, folder: 'Pictures', name: 'WhatsApp ' + stamp + ' ' + hex.slice(0, 6) + '.' + extension, blob: blob }, '*');
        }).catch(function () {});
    }
    try {
        var createObjectURL = URL.createObjectURL;
        URL.createObjectURL = function (object) {
            var address = createObjectURL.apply(this, arguments);
            try {
                if (object && typeof object.size === 'number' && object.size > 40000 && /^image\/(jpeg|png)$/.test(object.type || ''))
                    savePicture(object);
            } catch (e) {}
            return address;
        };
    } catch (e) {}

    // whatsapp redraws parts of the page all the time: the marks are checked once per frame at most
    var pending = false;
    function schedule() {
        if (pending)
            return;
        pending = true;
        requestAnimationFrame(function () {
            pending = false;
            try { layout(); } catch (e) {}
        });
    }
    new MutationObserver(schedule).observe(root, { childList: true, subtree: true });
    window.addEventListener('resize', schedule);
    document.addEventListener('DOMContentLoaded', schedule);
    addStyle();
    schedule();
})();
