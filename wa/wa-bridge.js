// the bridge between the native chat interface and the page of web.whatsapp.com. the core runs it with
// yozora_core_run_script in an isolated world of the top frame: it sees the document, not the scripts of the page.
// every call is this file followed by one expression whose value is a json text, see WAEngine.m (WACall)
//
// whatsapp changes its markup often. what the bridge leans on, from most to least stable: the data-id of a
// message (true_ for own messages, false_ for others), data-pre-plain-text of its text block, the ids #app,
// #side, #pane-side and #main, aria roles, span[title] of names, data-icon names, the data-ref of the login code.
// every lookup has a fallback, and a shape that is not found gives an empty answer rather than an error
var WA = (function () {
    'use strict';

    var TIME = /^(\d{1,2}[:.]\d{2}(\s?[ap]\.?m\.?)?|yesterday|today|monday|tuesday|wednesday|thursday|friday|saturday|sunday|\d{1,2}[\/.]\d{1,2}[\/.]\d{2,4})$/i;

    function q(selector, root) {
        try { return (root || document).querySelector(selector); } catch (e) { return null; }
    }
    function qa(selector, root) {
        try { return Array.prototype.slice.call((root || document).querySelectorAll(selector)); } catch (e) { return []; }
    }
    function first(selectors, root) {
        for (var i = 0; i < selectors.length; ++i) {
            var found = q(selectors[i], root);
            if (found)
                return found;
        }
        return null;
    }
    function rect(element) {
        var r = element.getBoundingClientRect();
        return { x: r.left + r.width / 2, y: r.top + r.height / 2, width: r.width, height: r.height, top: r.top, left: r.left };
    }
    function visible(element) {
        var r = element.getBoundingClientRect();
        return r.width > 0 && r.height > 0 && r.bottom > 0 && r.top < window.innerHeight && r.right > 0 && r.left < window.innerWidth;
    }

    // the text of a node as a person reads it: emoji are images with the character in alt, a br is a line break
    function text(node) {
        if (!node)
            return '';
        var out = '';
        var walk = function (n) {
            if (n.nodeType === 3) {
                out += n.nodeValue;
                return;
            }
            if (n.nodeType !== 1)
                return;
            var tag = n.tagName;
            if (tag === 'IMG') {
                out += n.getAttribute('alt') || '';
                return;
            }
            if (tag === 'BR') {
                out += '\n';
                return;
            }
            if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'svg' || tag === 'SVG')
                return;
            for (var c = n.firstChild; c; c = c.nextSibling)
                walk(c);
            if ((tag === 'DIV' || tag === 'P') && out && out.charAt(out.length - 1) !== '\n' && n.nextSibling)
                out += '\n';
        };
        walk(node);
        return out.replace(/‎|‏/g, '').replace(/\n{3,}/g, '\n\n').trim();
    }

    // the leaves of a row that hold text, in document order
    // the titles of the svg icons (ic-more-vert, msg-dblcheck) are names of pictures, not text
    function leaves(root) {
        var out = [];
        if (!root)
            return out;
        var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
        for (var n = walker.nextNode(); n; n = walker.nextNode()) {
            var parent = n.parentNode;
            if (parent && parent.closest && parent.closest('svg'))
                continue;
            var value = n.nodeValue.replace(/\u200e|\u200f/g, '').trim();
            if (value)
                out.push({ node: parent, text: value });
        }
        return out;
    }

    // the names of the icons of a node: data-icon of the older markup, the title of the svg of the newer one
    function icons(node) {
        var names = qa('[data-icon]', node).map(function (e) { return e.getAttribute('data-icon') || ''; });
        qa('svg title', node).forEach(function (t) { names.push(t.textContent || ''); });
        return names;
    }

    function hasIcon(node, pattern) {
        return icons(node).some(function (name) { return pattern.test(name); });
    }

    // "[10:21, 1/2/2026] Anna: " is what whatsapp writes before the text of a message when it is copied
    function parseMeta(value) {
        var result = { time: '', date: '', sender: '' };
        if (!value)
            return result;
        var match = /^\s*\[([^,\]]+),\s*([^\]]+)\]\s*(.*?):\s*$/.exec(value);
        if (!match)
            return result;
        result.time = match[1].trim();
        result.date = match[2].trim();
        result.sender = match[3].trim();
        return result;
    }

    function side() {
        return first(['#pane-side', '[aria-label="Chat list"]', '[data-testid="chat-list"]', '#side [role="grid"]', '#side']);
    }

    // the open chat: #main, or the column that holds the field to type in together with a header
    function main() {
        var found = q('#main');
        if (found)
            return found;
        var field = q('footer [contenteditable="true"]') || q('footer [role="textbox"]');
        for (var n = field; n && n !== document.body; n = n.parentNode) {
            if (n.nodeType === 1 && q('header', n) && !q('#pane-side', n) && !q('#side', n))
                return n;
        }
        return null;
    }

    function phase() {
        if (side())
            return 'ready';
        var code = q('[data-ref]');
        if (code || q('canvas[aria-label]'))
            return 'qr';
        var body = document.body ? (document.body.innerText || '').slice(0, 3000) : '';
        if (/use whatsapp on your phone|update (google )?chrome|browser is not supported|works with google chrome/i.test(body))
            return 'unsupported';
        if (q('progress') || /loading (your )?(chats|messages)|end-to-end encrypted/i.test(body))
            return 'syncing';
        return 'loading';
    }

    // the login code: the picture the page drew and the text it encodes. known is the data-ref the interface already has,
    // the picture is not sent again for it
    function qr(known) {
        var holder = q('[data-ref]');
        var ref = holder ? holder.getAttribute('data-ref') : '';
        var canvas = (holder && q('canvas', holder)) || q('canvas[aria-label]');
        var area = holder || (canvas && canvas.parentNode);
        var reload = null;
        if (area) {
            var scope = area.parentNode || area;
            reload = q('button', area) || q('[role="button"]', area) || q('span[data-icon*="refresh"]', scope);
        }
        var answer = { ref: ref || '', expired: !!reload && !canvas, png: '' };
        if (canvas && ref !== known) {
            try { answer.png = canvas.toDataURL('image/png'); } catch (e) { answer.png = ''; }
        }
        return answer;
    }

    function rowsOf(pane) {
        var rows = qa('[role="listitem"]', pane);
        if (!rows.length)
            rows = qa('[role="row"]', pane);
        if (!rows.length)
            rows = qa('div[tabindex="-1"]', pane).filter(function (r) { return q('span[title]', r); });
        return rows.filter(function (r) { return q('span[title]', r); });
    }

    function chat(row, pane) {
        var titles = qa('span[title]', row);
        var name = titles.length ? titles[0].getAttribute('title') : '';
        if (!name)
            return null;
        var texts = leaves(row);
        var time = '';
        var unread = 0;
        var badge = q('[aria-label*="unread" i]', row);
        if (badge) {
            var n = parseInt(text(badge), 10);
            unread = isNaN(n) ? 1 : n;
        }
        for (var i = 0; i < texts.length; ++i) {
            if (TIME.test(texts[i].text) && texts[i].text !== name) {
                time = texts[i].text;
                break;
            }
        }
        var preview = '';
        if (titles.length > 1)
            preview = titles[titles.length - 1].getAttribute('title') || '';
        if (!preview || preview === name) {
            preview = '';
            for (var j = texts.length - 1; j >= 0; --j) {
                var t = texts[j].text;
                if (t !== name && t !== time && !(badge && badge.contains(texts[j].node)) && t.length > preview.length)
                    preview = t;
                if (preview.length > 2)
                    break;
            }
        }
        var avatar = '';
        var image = q('img', row);
        if (image && /^https:/.test(image.src))
            avatar = image.src;
        var paneTop = pane.getBoundingClientRect().top;
        return {
            name: name,
            preview: preview.replace(/\s+/g, ' '),
            time: time,
            unread: unread,
            muted: hasIcon(row, /muted/),
            pinned: hasIcon(row, /pinned/),
            avatar: avatar,
            top: row.getBoundingClientRect().top,
            at: Math.max(0, (pane.scrollTop || 0) + row.getBoundingClientRect().top - paneTop - 10)
        };
    }

    function chats() {
        var pane = side();
        if (!pane)
            return { list: [], scrolled: 0 };
        var list = [];
        var seen = {};
        rowsOf(pane).forEach(function (row) {
            var c = chat(row, pane);
            if (c && !seen[c.name]) {
                seen[c.name] = true;
                list.push(c);
            }
        });
        // the list is virtual: rows stand where a transform puts them, not in the order of the document
        list.sort(function (a, b) { return a.top - b.top; });
        list.forEach(function (c) { delete c.top; });
        return { list: list, scrolled: Math.round(scroller(pane).scrollTop || 0) };
    }

    // the element that scrolls, the node itself or the nearest parent that has room to scroll
    function scroller(node) {
        for (var n = node; n && n !== document.body; n = n.parentNode) {
            if (n.nodeType !== 1)
                continue;
            var style = getComputedStyle(n);
            if (n.scrollHeight > n.clientHeight + 20 && /(auto|scroll)/.test(style.overflowY))
                return n;
        }
        return node;
    }

    function headerName() {
        var m = main();
        if (!m)
            return '';
        var header = q('header', m);
        if (!header)
            return '';
        var title = q('span[dir="auto"][title]', header) || q('span[dir="auto"]', header) || q('span[title]', header);
        if (title)
            return (title.getAttribute('title') || text(title)).trim();
        var first = leaves(header)[0];
        return first ? first.text : '';
    }

    // the row whatsapp marks as the open chat
    function selectedName() {
        var pane = side();
        if (!pane)
            return '';
        var marked = q('[aria-selected="true"]', pane);
        if (!marked)
            return '';
        var row = marked.closest('[role="listitem"]') || marked.closest('[role="row"]') || marked;
        var title = q('span[title]', row);
        return title ? title.getAttribute('title') : '';
    }

    // the name of the open chat: the selected row first, it is the same text as in the list
    function openName() {
        if (!main())
            return '';
        return selectedName() || headerName();
    }

    function headerStatus() {
        var m = main();
        var header = m && q('header', m);
        if (!header)
            return '';
        var name = headerName();
        var parts = leaves(header).map(function (l) { return l.text; }).filter(function (t) {
            return t !== name && !/^(ic|wds-ic)-[a-z-]+$/.test(t) && t.length < 120;
        });
        return parts.length ? parts[parts.length - 1] : '';
    }

    function kindOf(node, body) {
        if (hasIcon(node, /recalled|revoked/))
            return 'deleted';
        if (q('audio', node) || hasIcon(node, /audio|ptt|voice/))
            return 'voice';
        if (q('[title^="Download"]', node) || hasIcon(node, /document|doc-/))
            return 'document';
        if (q('video', node) || hasIcon(node, /media-play|video/))
            return 'video';
        var images = qa('img', node).filter(function (img) {
            return /^(blob:|data:)/.test(img.src) && !img.classList.contains('emoji') && img.naturalWidth > 40;
        });
        if (images.length)
            return 'image';
        if (hasIcon(node, /location/))
            return 'location';
        return body ? 'text' : 'other';
    }

    function statusOf(node) {
        var name = '';
        var label = '';
        var icon = q('[data-icon^="msg-"]', node);
        if (icon) {
            name = icon.getAttribute('data-icon');
            label = icon.getAttribute('aria-label') || (icon.parentNode && icon.parentNode.getAttribute && icon.parentNode.getAttribute('aria-label')) || '';
        } else {
            var title = qa('svg title', node).filter(function (t) { return /^msg-/.test(t.textContent || ''); })[0];
            if (!title)
                return '';
            name = title.textContent;
            var holder = title.closest('[aria-label]');
            label = holder ? holder.getAttribute('aria-label') || '' : '';
        }
        if (/read/i.test(label) || /ack/.test(name))
            return 'read';
        if (/dblcheck/.test(name))
            return 'delivered';
        if (/check/.test(name))
            return 'sent';
        if (/time|clock/.test(name))
            return 'pending';
        return '';
    }

    // the text of a message without the message it answers: the quote comes first and has its own selectable text
    function bodyOf(node) {
        var parts = qa('span.selectable-text, .copyable-text span[dir]', node).filter(function (s) {
            for (var p = s.parentNode; p && p !== node; p = p.parentNode) {
                if (p.nodeType === 1 && ((p.getAttribute('aria-label') || '').indexOf('Quoted') === 0 || p.classList.contains('quoted-mention')))
                    return false;
            }
            return true;
        });
        if (!parts.length)
            return '';
        // a span that holds another candidate is counted once, the outer one
        var outer = parts.filter(function (s) { return !parts.some(function (o) { return o !== s && o.contains(s); }); });
        return text(outer[outer.length - 1]);
    }

    function quoteOf(node) {
        var quote = q('[aria-label^="Quoted"]', node) || q('.quoted-mention', node);
        if (!quote)
            return '';
        return text(quote).slice(0, 200);
    }

    // a steady id for a message without data-id: its copy line and its text
    function syntheticId(node, mine) {
        var meta = q('[data-pre-plain-text]', node);
        var key = (meta ? meta.getAttribute('data-pre-plain-text') : '') + '|' + text(node).slice(0, 80);
        var hash = 0;
        for (var i = 0; i < key.length; ++i)
            hash = (hash * 31 + key.charCodeAt(i)) | 0;
        return (mine ? 'true_' : 'false_') + 'x' + (hash >>> 0).toString(36);
    }

    function isMine(node) {
        var id = node.getAttribute('data-id') || '';
        if (/^true_/.test(id))
            return true;
        if (/^false_/.test(id))
            return false;
        return !!(node.closest('.message-out') || q('.message-out', node) || /message-out/.test(String(node.className || '')));
    }

    // the boxes of the messages of the open chat, newest last: data-id of each message first, then the classes
    // message-in and message-out, then the copy lines (data-pre-plain-text), each climbed up to its row
    function messageNodes(m) {
        var nodes = qa('[data-id]', m).filter(function (n) { return /^(true|false)_/.test(n.getAttribute('data-id') || ''); });
        nodes = nodes.filter(function (n) { return !nodes.some(function (o) { return o !== n && o.contains(n); }); });
        if (nodes.length)
            return nodes;
        nodes = qa('.message-in, .message-out', m);
        if (nodes.length)
            return nodes;
        var found = [];
        qa('[data-pre-plain-text]', m).forEach(function (meta) {
            var row = meta.closest('[role="row"]') || (meta.parentNode && meta.parentNode.parentNode) || meta;
            if (found.indexOf(row) < 0)
                found.push(row);
        });
        return found;
    }

    function message(node) {
        var mine = isMine(node);
        var id = node.getAttribute('data-id');
        if (!id || !/^(true|false)_/.test(id))
            id = syntheticId(node, mine);
        var meta = q('[data-pre-plain-text]', node);
        var info = parseMeta(meta ? meta.getAttribute('data-pre-plain-text') : '');
        var body = bodyOf(node);
        var kind = kindOf(node, body);
        if (!info.time) {
            var texts = leaves(node);
            for (var i = texts.length - 1; i >= 0; --i) {
                if (TIME.test(texts[i].text)) {
                    info.time = texts[i].text;
                    break;
                }
            }
        }
        var caption = '';
        if (kind !== 'text' && body) {
            caption = body;
            body = '';
        }
        return {
            type: 'message',
            id: id,
            mine: mine,
            text: body,
            caption: caption,
            kind: kind,
            time: info.time,
            date: info.date,
            sender: info.sender,
            quote: quoteOf(node),
            status: mine ? statusOf(node) : ''
        };
    }

    function messages(limit) {
        var m = main();
        if (!m)
            return null;
        var items = [];
        var seen = {};
        var nodes = messageNodes(m);
        var rows = qa('[role="row"]', m);
        var add = function (node) {
            var item = message(node);
            if (seen[item.id])
                return;
            seen[item.id] = true;
            items.push(item);
        };
        var related = function (row, node) { return row.contains(node) || node.contains(row); };
        if (rows.length && nodes.length && rows.some(function (r) { return nodes.some(function (n) { return related(r, n); }); })) {
            // rows in order; a row without a message is a day or a line of the system (a person joined, the codes changed)
            rows.forEach(function (row) {
                var inside = nodes.filter(function (n) { return related(row, n); });
                if (inside.length) {
                    inside.forEach(add);
                    return;
                }
                var line = text(row);
                if (line && line.length < 200)
                    items.push({ type: 'note', id: 'note:' + items.length + ':' + line, text: line });
            });
        } else
            nodes.forEach(add);
        if (items.length > limit)
            items = items.slice(items.length - limit);
        return { name: openName(), status: headerStatus(), items: items };
    }

    function rowNamed(name) {
        var pane = side();
        if (!pane)
            return null;
        var rows = rowsOf(pane);
        for (var i = 0; i < rows.length; ++i) {
            var title = q('span[title]', rows[i]);
            if (title && title.getAttribute('title') === name)
                return rows[i];
        }
        return null;
    }

    function fire(element, names) {
        names.forEach(function (name) {
            var Kind = /^(pointer)/.test(name) && window.PointerEvent ? PointerEvent : MouseEvent;
            element.dispatchEvent(new Kind(name, { bubbles: true, cancelable: true, view: window, button: 0, buttons: name === 'mousedown' || name === 'pointerdown' ? 1 : 0 }));
        });
    }

    function composer() {
        return first(['#main footer [contenteditable="true"]', '#main footer [role="textbox"]', 'footer [contenteditable="true"]']);
    }

    function sendButton() {
        var icon = q('#main footer [data-icon="send"]') || q('#main footer [data-icon*="send"]');
        if (icon)
            return icon.closest('button') || icon.closest('[role="button"]') || icon;
        return q('#main footer button[aria-label="Send"]');
    }

    return {
        parseMeta: parseMeta,

        // what the interface draws, in one call: the phase, and the parts the interface asks for
        snapshot: function (options) {
            options = options || {};
            var answer = { phase: phase(), title: document.title || '' };
            if (answer.phase === 'qr')
                answer.qr = qr(options.knownRef || '');
            if (answer.phase === 'ready') {
                if (options.chats)
                    answer.chats = chats();
                answer.open = openName();
                answer.hasMain = !!main();
                if (options.messages)
                    answer.chat = messages(options.limit || 200);
            }
            return answer;
        },

        reloadQR: function () {
            var holder = q('[data-ref]');
            var area = holder || (q('canvas[aria-label]') || {}).parentNode;
            var button = area && (q('button', area) || q('[role="button"]', area));
            if (button) {
                button.click();
                return { ok: true };
            }
            return { ok: false };
        },

        // where to tap to open a chat. a row outside the view is scrolled into it first and the interface asks again
        chatTarget: function (name, at) {
            var pane = side();
            if (!pane)
                return { ok: false };
            var row = rowNamed(name);
            if (!row) {
                scroller(pane).scrollTop = at || 0;
                return { ok: false, retry: true };
            }
            if (!visible(row)) {
                row.scrollIntoView({ block: 'center' });
                return { ok: false, retry: true };
            }
            var cell = q('[role="gridcell"]', row) || row;
            return { ok: true, point: rect(cell), before: openName() };
        },

        // after a tap: what is open now. the interface compares it with the name of the row and with before
        openState: function () {
            return { open: openName(), selected: selectedName(), header: headerName(), hasMain: !!main() };
        },

        // the second way to open a chat, for when the tap of the core did not: script events on the row
        clickChat: function (name) {
            var row = rowNamed(name);
            if (!row)
                return { ok: false };
            // the handler sits on one of the nested boxes of the row, which one changes with the versions of the page:
            // the events go to the innermost box under the name, they bubble up through all the others
            var title = q('span[title]', row);
            var target = (title && title.parentNode) || q('[role="gridcell"]', row) || row;
            fire(target, ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']);
            return { ok: true };
        },

        // the third way: the row focused and enter pressed, as the keyboard of a computer opens it
        keyChat: function (name) {
            var row = rowNamed(name);
            if (!row)
                return { ok: false };
            var focusable = row.hasAttribute('tabindex') ? row : (q('[tabindex]', row) || row.closest('[tabindex]') || row);
            try { focusable.focus(); } catch (e) {}
            ['keydown', 'keypress', 'keyup'].forEach(function (kind) {
                focusable.dispatchEvent(new KeyboardEvent(kind, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true }));
            });
            return { ok: true };
        },

        moreChats: function () {
            var pane = side();
            if (!pane)
                return { ok: false };
            var box = scroller(pane);
            box.scrollTop = box.scrollTop + box.clientHeight * 0.9;
            return { ok: true, top: box.scrollTop, end: box.scrollTop + box.clientHeight >= box.scrollHeight - 4 };
        },

        chatsTop: function () {
            var pane = side();
            if (pane)
                scroller(pane).scrollTop = 0;
            return { ok: !!pane };
        },

        // the chat closed the way the escape key closes it, so the page does not mark what comes in as read while the
        // person looks at the list
        closeChat: function () {
            if (!main())
                return { ok: true };
            var target = document.activeElement || document.body;
            ['keydown', 'keyup'].forEach(function (name) {
                target.dispatchEvent(new KeyboardEvent(name, { key: 'Escape', code: 'Escape', keyCode: 27, which: 27, bubbles: true, cancelable: true }));
            });
            return { ok: true, closed: !main() };
        },

        // older messages: the list of the chat scrolled to its top, whatsapp then loads the page before
        older: function () {
            var m = main();
            var node = m && (q('[role="row"]', m) || q('[data-id]', m));
            if (!node)
                return { ok: false };
            var box = scroller(node);
            box.scrollTop = 0;
            return { ok: true };
        },

        // the newest messages back in view, so whatsapp marks them read and keeps the list following new ones
        newest: function () {
            var m = main();
            var rows = m ? qa('[role="row"]', m) : [];
            if (!rows.length)
                return { ok: false };
            var box = scroller(rows[rows.length - 1]);
            box.scrollTop = box.scrollHeight;
            return { ok: true };
        },

        // the field to type into: focused, with the caret at its end, and where it stands for a tap
        composer: function () {
            var field = composer();
            if (!field)
                return { ok: false };
            field.focus();
            try {
                var range = document.createRange();
                range.selectNodeContents(field);
                range.collapse(false);
                var selection = window.getSelection();
                selection.removeAllRanges();
                selection.addRange(range);
            } catch (e) {}
            return { ok: true, point: rect(field), text: text(field), focused: document.activeElement === field || field.contains(document.activeElement) };
        },

        composerText: function () {
            var field = composer();
            return { ok: !!field, text: field ? text(field) : '' };
        },

        lineBreak: function () {
            var field = composer();
            if (!field)
                return { ok: false };
            var ok = false;
            try { ok = document.execCommand('insertLineBreak'); } catch (e) {}
            return { ok: ok };
        },

        sendTarget: function () {
            var button = sendButton();
            return button ? { ok: true, point: rect(button) } : { ok: false };
        },

        clickSend: function () {
            var button = sendButton();
            if (!button)
                return { ok: false };
            fire(button, ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']);
            return { ok: true };
        },

        // the picture of a message, made smaller, as a jpeg data address. null while it is still loading
        image: function (id, size) {
            var node = null;
            var m = main();
            var all = m ? messageNodes(m) : [];
            for (var i = 0; i < all.length; ++i) {
                var known = all[i].getAttribute('data-id');
                if (known === id || (!known && syntheticId(all[i], isMine(all[i])) === id)) {
                    node = all[i];
                    break;
                }
            }
            if (!node)
                return { ok: false };
            var best = null;
            qa('img', node).forEach(function (img) {
                if (!/^(blob:|data:)/.test(img.src) || img.classList.contains('emoji') || !img.complete || !img.naturalWidth)
                    return;
                if (!best || img.naturalWidth * img.naturalHeight > best.naturalWidth * best.naturalHeight)
                    best = img;
            });
            if (!best)
                return { ok: false, pending: true };
            var limit = size || 480;
            var scale = Math.min(1, limit / Math.max(best.naturalWidth, best.naturalHeight));
            var canvas = document.createElement('canvas');
            canvas.width = Math.max(1, Math.round(best.naturalWidth * scale));
            canvas.height = Math.max(1, Math.round(best.naturalHeight * scale));
            try {
                canvas.getContext('2d').drawImage(best, 0, 0, canvas.width, canvas.height);
                return { ok: true, data: canvas.toDataURL('image/jpeg', 0.75) };
            } catch (e) {
                return { ok: false };
            }
        },

        // the shape of the page around the chat list and the open chat, with no text, names or pictures in it: tags, ids,
        // roles, data-icon, data-testid, tabindex, aria-selected, and whether an aria-label is there. for a report when the
        // markup of whatsapp changed
        diagnose: function () {
            var lines = [];
            var keep = ['id', 'role', 'data-icon', 'data-testid', 'tabindex', 'aria-selected', 'contenteditable', 'data-tab'];
            var walk = function (node, depth, budget) {
                if (!node || node.nodeType !== 1 || lines.length >= budget || depth > 14)
                    return;
                var parts = [node.tagName.toLowerCase()];
                keep.forEach(function (a) {
                    if (node.hasAttribute(a))
                        parts.push(a + '=' + String(node.getAttribute(a)).slice(0, 30));
                });
                if (node.hasAttribute('title'))
                    parts.push('title');
                if (node.hasAttribute('aria-label'))
                    parts.push('aria-label');
                if (node.hasAttribute('data-id'))
                    parts.push('data-id=' + String(node.getAttribute('data-id')).slice(0, 5));
                if (node.hasAttribute('data-pre-plain-text'))
                    parts.push('data-pre-plain-text');
                lines.push(new Array(depth + 1).join(' ') + parts.join(' '));
                for (var c = node.firstElementChild; c; c = c.nextElementSibling)
                    walk(c, depth + 1, budget);
            };
            var pane = side();
            lines.push('phase ' + phase() + ' main ' + !!main() + ' open ' + (openName() ? 'yes' : 'no') + ' rows ' + (pane ? rowsOf(pane).length : 0));
            if (pane) {
                lines.push('-- first row');
                walk(rowsOf(pane)[0], 0, 80);
            }
            var m = main();
            if (m) {
                lines.push('-- header');
                walk(q('header', m), 0, 140);
                lines.push('-- first message');
                walk(q('[data-id]', m), 0, 200);
                lines.push('-- footer');
                walk(q('footer', m), 0, 260);
            } else {
                lines.push('-- app');
                walk(q('#app'), 0, 200);
            }
            return { text: lines.join('\n') };
        },

        // logging out the way the page does it, so the phone drops this device from its list: the menu of the side bar,
        // its log out item, then the confirmation. each call takes the next step that is on the screen, the interface
        // calls it a few times with a pause between
        logOutStep: function () {
            var press = function (element) {
                (element.closest('button') || element.closest('[role="button"]') || element).click();
            };
            var matching = function (selector) {
                return qa(selector).filter(function (e) { return /^\s*log ?out\s*$/i.test(text(e)) && visible(e); });
            };
            var confirm = matching('[role="dialog"] button, [data-animate-modal-popup] button, [role="dialog"] [role="button"]');
            if (confirm.length) {
                press(confirm[confirm.length - 1]);
                return { step: 'confirm' };
            }
            var item = matching('[role="application"] li, [role="menu"] [role="button"], [role="menuitem"], li[role="button"], li div');
            if (item.length) {
                press(item[0]);
                return { step: 'item' };
            }
            var menu = q('#side header [data-icon="menu"]') || q('header [data-icon="menu"]') || q('[aria-label="Menu"]') || q('[data-icon*="more"]');
            if (menu) {
                press(menu);
                return { step: 'menu' };
            }
            return { step: phase() === 'qr' ? 'done' : 'none' };
        }
    };
})();
