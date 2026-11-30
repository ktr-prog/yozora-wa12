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
//   data-yz="rail"  the narrow bar of icons at the left (chats, status, channels, communities, calls, settings): hidden,
//                   its buttons stand as tabs under the title of the list instead (#yz-tabs)
//   data-yz="extra" a panel right of the chat (contact info, search in the chat, starred messages)
// <html> carries data-yz-chat while a chat is open, data-yz-hidden="1" while the app is in the background
(function () {
    'use strict';
    if (window.__yozorwa)
        return;
    window.__yozorwa = true;
    // the root element may not exist yet at document-start (whatsapp reloads itself into a new version): it is read
    // when needed, and a stand-in takes the attributes until it is there
    var standIn = document.createElement('html');
    function R() { return document.documentElement || standIn; }

    // the app is hidden: whatsapp then sends its notifications and leaves new messages unread. the app sets the
    // attribute and sends visibilitychange (WAEngine.m, setHidden:)
    var hidden = function () { var element = document.documentElement; return !!element && element.getAttribute('data-yz-hidden') === '1'; };
    try {
        Object.defineProperty(Document.prototype, 'hidden', { configurable: true, get: function () { return hidden(); } });
        Object.defineProperty(Document.prototype, 'visibilityState', { configurable: true, get: function () { return hidden() ? 'hidden' : 'visible'; } });
        var hasFocus = Document.prototype.hasFocus;
        Document.prototype.hasFocus = function () { return !hidden() && hasFocus.call(this); };
    } catch (e) {}

    // the app starts whatsapp offline from its stored files: whatsapp must not wait for a network before it opens the
    // chats it holds. it hears of the network through its own connection, which fails at once offline
    try {
        Object.defineProperty(Navigator.prototype, 'onLine', { configurable: true, get: function () { return true; } });
        window.addEventListener('offline', function (event) { event.stopImmediatePropagation(); }, true);
    } catch (e) {}

    // what the page shows while it starts, every 5 s until the chats are there: the log of the app tells where a start
    // stops. only the start screen, never the chats
    var started = Date.now();
    var progress = setInterval(function () {
        if (document.getElementById('side') || Date.now() - started > 300000) {
            clearInterval(progress);
            return;
        }
        var app = document.getElementById('app');
        var text = app ? (app.innerText || '').replace(/\s+/g, ' ').slice(0, 100) : '(no #app)';
        console.log('yozorwa: starting ' + Math.round((Date.now() - started) / 1000) + ' s, ' + document.scripts.length + ' scripts: ' + text);
    }, 5000);

    var CSS = [
        // nothing wider than the phone: whatsapp sets minimum widths for a computer window
        'html, body, #app { min-width: 0 !important; max-width: 100vw !important; overflow: hidden !important; }',
        'html, body { -webkit-tap-highlight-color: transparent; -webkit-text-size-adjust: 100%; overscroll-behavior: none; background: #000; }',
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
        'html[data-yz-chat] [data-yz="side"] { display: none !important; }',
        // the rail is gone: its buttons are the tabs under the title of the list
        '[data-yz="rail"] { display: none !important; }',
        '#yz-tabs { display: flex; flex: none; justify-content: space-around; align-items: stretch; padding: 2px 4px 6px; background: #000;',
        '  border-bottom: 1px solid #1c1c1c; }',
        '#yz-tabs button { flex: 1 1 0; display: flex; flex-direction: column; align-items: center; gap: 2px; min-width: 0; border: 0; margin: 0;',
        '  padding: 6px 2px; background: transparent; color: #aebac1; font: inherit; font-size: 11px; border-radius: 10px; -webkit-appearance: none; }',
        '#yz-tabs button[data-active] { color: #e9edef; background: #1c1c1c; }',
        // what a phone does not need in the list: the filter chips (all, unread, favourites, groups) and locked chats
        '[data-yz-hide] { display: none !important; }',
        // no hover bubbles: a finger is not a mouse
        '[role="tooltip"], [data-yz-tip] { display: none !important; }',
        // the start screen ("loading your chats") black too
        'html, body, #app, #app > div, #app > div > div { background-color: #000 !important; }',
        // true black for an oled screen: the big surfaces here, the colours of whatsapp's theme in #yz-oled (oled())
        '#app, #side, #pane-side, [data-yz="side"], [data-yz="main"], #main, #side header, #main header, #main footer { background-color: #000 !important; }',
        '#yz-tabs button > span:first-child { display: flex; width: 24px; height: 24px; align-items: center; justify-content: center; }',
        '#yz-tabs svg { width: 24px; height: 24px; }',
        '#yz-tabs button > span:last-child { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 100%; }',
        // no transitions: each one repaints for its whole time, and the engine paints without a gpu path for most of them
        '*, *::before, *::after { transition-duration: 0s !important; transition-delay: 0s !important; }',
        'html:not([data-yz-chat]) [data-yz="main"], html:not([data-yz-chat]) [data-yz="extra"] { display: none !important; }',
        // a panel beside the chat covers the screen, it has its own close button
        'html[data-yz-chat] [data-yz="extra"] { position: fixed !important; left: 0 !important; top: 0 !important; width: 100vw !important; height: 100% !important;',
        '  max-width: none !important; min-width: 0 !important; z-index: 40 !important; }',
        // room for the back button at the left of the header of the chat
        // the header of the chat stays at the top; the back button is its first item
        'html[data-yz-chat] #main header { position: sticky !important; top: 0 !important; z-index: 20 !important; }',
        '#main header > #yz-back { position: static; flex: none; width: 40px; height: 40px; margin: 0 4px 0 -8px; }',
        '#yz-back { position: fixed; left: 0; top: 0; width: 44px; height: 60px; z-index: 30; display: none; align-items: center; justify-content: center;',
        '  border: 0; margin: 0; padding: 0; background: transparent; color: #aebac1; -webkit-appearance: none; }',
        'html[data-yz-chat] #yz-back { display: flex; }',
        '#yz-back svg { width: 24px; height: 24px; }',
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
        var parent = document.head || document.documentElement;
        if (parent)
            parent.appendChild(style);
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
            if (!R().hasAttribute('data-yz-chat'))
                R().setAttribute('data-yz-chat', '');
        } else if (R().hasAttribute('data-yz-chat'))
            R().removeAttribute('data-yz-chat');
        if (!side) {
            // the login page: its code is there, or the button for a new one
            var landing = !!(document.querySelector('[data-ref]') || document.querySelector('canvas[aria-label]'));
            if (landing !== R().hasAttribute('data-yz-landing')) {
                if (landing)
                    R().setAttribute('data-yz-landing', '');
                else
                    R().removeAttribute('data-yz-landing');
            }
            return;
        }
        if (R().hasAttribute('data-yz-landing'))
            R().removeAttribute('data-yz-landing');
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
        placeTabs();
        if (Date.now() - tidied > 1000) {
            tidied = Date.now();
            tidy(found.side);
            if (!oledDone && Date.now() - sideSince > 3000) {
                oledDone = true;
                oled();
            }
        }
    }

    // the filter chips over the list and the entry of locked chats: found by their words (whatsapp's classes change),
    // once a second at most
    var tidied = 0, sideSince = Date.now(), oledDone = false;
    var FILTERS = /^(alle|ungelesen|gelesen|favoriten|gruppen|kontakte|entw\u00fcrfe|all|unread|read|favou?rites|groups|contacts|drafts)$/i;
    var LOCKED = /^(gesperrte chats|locked chats)/i;
    function tidy(side) {
        var chips = [];
        var walker = document.createTreeWalker(side, NodeFilter.SHOW_TEXT, null, false);
        for (var node = walker.nextNode(), n = 0; node && n < 4000; node = walker.nextNode(), ++n) {
            var text = node.data.trim();
            if (!text || text.length > 30)
                continue;
            var element = node.parentElement;
            if (!element || element.closest('[data-yz-hide]'))
                continue;
            // the box around the words alone (an icon, a count): up while the text stays short
            var box = element;
            while (box.parentElement && box.parentElement !== side && (box.parentElement.textContent || '').trim().length <= text.length + 6)
                box = box.parentElement;
            if (FILTERS.test(text))
                chips.push(box);
            else if (LOCKED.test(text))
                box.setAttribute('data-yz-hide', '');
        }
        if (chips.length < 2)
            return;
        // the row of chips: the smallest box that holds them all
        var row = chips[0].parentElement;
        while (row && row !== side && !chips.every(function (chip) { return row.contains(chip); }))
            row = row.parentElement;
        if (row && row !== side && (row.textContent || '').length < 200)
            row.setAttribute('data-yz-hide', '');
    }

    // whatsapp's dark theme in true black: its colour variables that are near black become black, the dark grey of
    // panels a deeper grey. kept between launches, so the next start is black from its first frame
    var oledSheet = null;
    function applyOled(text) {
        try {
            if (!oledSheet) {
                oledSheet = new CSSStyleSheet();
                document.adoptedStyleSheets = document.adoptedStyleSheets.concat([oledSheet]);
            }
            oledSheet.replaceSync(text);
        } catch (e) {}
    }
    function lightness(value) {
        var m = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(value);
        var r, g, b, a = 1;
        if (m) {
            var hex = m[1].length === 3 ? m[1].replace(/./g, '$&$&') : m[1];
            r = parseInt(hex.slice(0, 2), 16); g = parseInt(hex.slice(2, 4), 16); b = parseInt(hex.slice(4, 6), 16);
        } else if ((m = /^rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)(?:[,\s/]+([\d.]+%?))?\s*\)$/i.exec(value))) {
            r = +m[1]; g = +m[2]; b = +m[3];
            if (m[4]) a = m[4].slice(-1) === '%' ? parseFloat(m[4]) / 100 : parseFloat(m[4]);
        } else
            return -1;
        if (a < 0.9)
            return -1;
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
    }
    function oled() {
        var rules = [];
        var seen = {};
        function consider(name, value) {
            if (name.indexOf('--') !== 0 || seen[name])
                return;
            var l = lightness(String(value).trim());
            if (l < 0)
                return;
            seen[name] = true;
            if (l < 0.09)
                rules.push(name + ': #000 !important;');
            else if (l < 0.2)
                rules.push(name + ': #141414 !important;');
        }
        [document.documentElement, document.body].forEach(function (element) {
            if (!element)
                return;
            var style = getComputedStyle(element);
            for (var i = 0; i < style.length; ++i)
                consider(style[i], style.getPropertyValue(style[i]));
        });
        // the sheets the page may read (its own and those served with cors)
        Array.prototype.forEach.call(document.styleSheets, function (sheet) {
            var list;
            try { list = sheet.cssRules; } catch (e) { return; }
            Array.prototype.forEach.call(list || [], function (rule) {
                if (!rule.style || !/dark|:root|html|body/i.test(rule.selectorText || ''))
                    return;
                for (var i = 0; i < rule.style.length; ++i)
                    consider(rule.style[i], rule.style.getPropertyValue(rule.style[i]));
            });
        });
        if (!rules.length)
            return;
        var text = 'html, body, .dark, body.dark, #app { ' + rules.join(' ') + ' }';
        applyOled(text);
        try { localStorage.setItem('yozorwa-oled', text); } catch (e) {}
        console.log('yozorwa: true black for ' + rules.length + ' colours');
    }
    try {
        var keptOled = localStorage.getItem('yozorwa-oled');
        if (keptOled)
            applyOled(keptOled);
    } catch (e) {}

    // the tabs: one per button of the hidden rail (not the profile picture, not meta ai), with its icon and its label;
    // a tap clicks the rail button, so whatsapp opens the list as it does on a computer
    var tabs = null, tabsSignature = '';
    function railButtons() {
        var rail = document.querySelector('[data-yz="rail"]');
        if (!rail)
            return [];
        return Array.prototype.filter.call(rail.querySelectorAll('button[aria-label], [role="button"][aria-label]'), function (button) {
            var label = button.getAttribute('aria-label') || '';
            if (button.querySelector('img') || /meta ai|kan(ä|a)le|channel|communit|medien|media/i.test(label))
                return false;
            // a labelled box inside another labelled button is the same button
            for (var up = button.parentElement; up && up !== rail; up = up.parentElement)
                if (up.matches('button[aria-label], [role="button"][aria-label]'))
                    return false;
            return true;
        });
    }
    function active(button) {
        return ['aria-pressed', 'aria-selected', 'aria-current', 'data-active'].some(function (name) {
            var value = button.getAttribute(name);
            return value && value !== 'false';
        }) || !!button.querySelector('[aria-pressed="true"], [aria-selected="true"]');
    }
    function placeTabs() {
        var side = document.querySelector('[data-yz="side"]');
        var buttons = railButtons();
        if (!side || buttons.length < 2)
            return;
        var signature = buttons.map(function (b) { return b.getAttribute('aria-label'); }).join('|');
        if (!tabs || signature !== tabsSignature) {
            tabsSignature = signature;
            if (!tabs) {
                tabs = document.createElement('nav');
                tabs.id = 'yz-tabs';
            }
            while (tabs.firstChild)
                tabs.removeChild(tabs.firstChild);
            buttons.forEach(function (button, index) {
                var tab = document.createElement('button');
                tab.type = 'button';
                var icon = document.createElement('span');
                var svg = button.querySelector('svg');
                if (svg)
                    icon.appendChild(svg.cloneNode(true));
                var label = document.createElement('span');
                label.textContent = button.getAttribute('aria-label');
                tab.appendChild(icon);
                tab.appendChild(label);
                tab.addEventListener('click', function (event) {
                    event.preventDefault();
                    event.stopPropagation();
                    var current = railButtons()[index];
                    if (current)
                        current.click();
                    schedule();
                }, true);
                tabs.appendChild(tab);
            });
        }
        buttons.forEach(function (button, index) {
            var tab = tabs.children[index];
            var on = active(button);
            if (tab && on !== tab.hasAttribute('data-active')) {
                if (on)
                    tab.setAttribute('data-active', '');
                else
                    tab.removeAttribute('data-active');
            }
        });
        // under the title of whatever list the column shows (chats, status, channels, calls)
        var header = side.querySelector('header');
        if (header && header.parentNode) {
            if (tabs.parentNode !== header.parentNode || tabs.previousSibling !== header)
                header.parentNode.insertBefore(tabs, header.nextSibling);
        } else if (tabs.parentNode !== side)
            side.insertBefore(tabs, side.firstChild);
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
        // in the header of the open chat, as its first item; over the top left corner while there is none
        var header = document.querySelector('#main header');
        if (header) {
            if (backButton.parentNode !== header || header.firstChild !== backButton)
                header.insertBefore(backButton, header.firstChild);
        } else if (backButton.parentNode !== document.body)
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
    // the header of the chat stays: whatever scrolled a box around it to show the field (the keyboard came) goes back
    function keepHeader() {
        var header = document.querySelector('#main header');
        for (var box = header && header.parentElement; box; box = box.parentElement)
            if (box.scrollTop)
                box.scrollTop = 0;
        if (window.scrollX || window.scrollY)
            window.scrollTo(0, 0);
    }
    document.addEventListener('focusin', function () {
        [0, 100, 300, 600, 1000].forEach(function (delay) { setTimeout(keepHeader, delay); });
    }, true);
    window.addEventListener('resize', function () { setTimeout(keepHeader, 50); });

    // the chat list draws only the rows in sight and builds the others as they scroll in, which the interpreter does too
    // slowly to keep up: the list says it is three screens tall, so whatsapp keeps the rows of the next screens built
    try {
        var clientHeight = Object.getOwnPropertyDescriptor(Element.prototype, 'clientHeight');
        Object.defineProperty(Element.prototype, 'clientHeight', { configurable: true, get: function () {
            var height = clientHeight.get.call(this);
            return this.id === 'pane-side' && height > 0 ? height * 3 : height;
        } });
    } catch (e) {}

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
            window.postMessage({ yozorwaDownload: true, folder: 'Pictures', hash: hex.slice(0, 6), name: 'WhatsApp ' + stamp + ' ' + hex.slice(0, 6) + '.' + extension, blob: blob }, '*');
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
    // while the list scrolls whatsapp changes rows every frame: the layout then runs five times a second, at once only when
    // a chat opened or closed
    var pending = false, lastLayout = 0, lastMain = false;
    function run() {
        pending = false;
        lastLayout = Date.now();
        lastMain = !!document.getElementById('main');
        try { layout(); } catch (e) {}
    }
    function schedule() {
        if (pending)
            return;
        pending = true;
        var wait = 200 - (Date.now() - lastLayout);
        if (wait <= 0 || !!document.getElementById('main') !== lastMain)
            requestAnimationFrame(run);
        else
            setTimeout(function () { requestAnimationFrame(run); }, wait);
    }
    new MutationObserver(schedule).observe(document, { childList: true, subtree: true });
    window.addEventListener('resize', schedule);
    document.addEventListener('DOMContentLoaded', schedule);
    addStyle();
    schedule();
})();
