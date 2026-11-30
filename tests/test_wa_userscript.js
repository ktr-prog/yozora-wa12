// the user script of the phone layout (wa/whatsapp-phone.user.js) without a browser: its metadata as the engine reads
// it, and its marks on a small document shaped like whatsapp web on a computer (a rail of icons, the list, the chat, a
// panel of contact info). the real page is checked on a phone
'use strict';

const fs = require('fs');
const path = require('path');
const vm = require('vm');
const assert = require('assert');

const source = fs.readFileSync(path.join(__dirname, '..', 'wa', 'whatsapp-phone.user.js'), 'utf8');

// ---- a document small enough to write here: elements, attributes, rects, simple selectors
class Element {
    constructor(tag, attributes, rect) {
        this.tagName = tag.toUpperCase();
        this.attributes = Object.assign({}, attributes || {});
        this.children = [];
        this.parentElement = null;
        this.rect = rect || { left: 0, top: 0, width: 0, height: 0 };
        this.listeners = {};
        const props = {};
        this.style = { setProperty: (k, v) => { props[k] = v; }, props };
    }
    get id() { return this.attributes.id || ''; }
    set id(value) { this.attributes.id = value; }
    get firstElementChild() { return this.children[0] || null; }
    get isConnected() { let n = this; while (n.parentElement) n = n.parentElement; return n.tagName === 'HTML'; }
    getAttribute(name) { return Object.prototype.hasOwnProperty.call(this.attributes, name) ? String(this.attributes[name]) : null; }
    setAttribute(name, value) { this.attributes[name] = String(value); }
    hasAttribute(name) { return Object.prototype.hasOwnProperty.call(this.attributes, name); }
    removeAttribute(name) { delete this.attributes[name]; }
    appendChild(child) { child.parentElement = this; this.children.push(child); return child; }
    contains(other) { for (let n = other; n; n = n.parentElement) if (n === this) return true; return false; }
    getBoundingClientRect() { const r = this.rect; return { left: r.left, top: r.top, width: r.width, height: r.height, right: r.left + r.width, bottom: r.top + r.height }; }
    addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); }
    dispatchEvent(event) { (this.listeners[event.type] || []).forEach((fn) => fn(event)); return true; }
    click() { this.dispatchEvent({ type: 'click', preventDefault() {}, stopPropagation() {} }); }
    get textContent() { return this.text || ''; }
    set textContent(value) { this.text = value; }
    descendants() { const out = []; const walk = (n) => n.children.forEach((c) => { out.push(c); walk(c); }); walk(this); return out; }
    querySelectorAll(selector) { return this.descendants().filter((e) => selector.split(',').some((part) => matches(e, part.trim()))); }
    querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
    matches(selector) { return selector.split(',').some((part) => matches(this, part.trim())); }
    get firstChild() { return this.children[0] || null; }
    get parentNode() { return this.parentElement; }
    get previousSibling() { const p = this.parentElement; if (!p) return null; const i = p.children.indexOf(this); return i > 0 ? p.children[i - 1] : null; }
    get nextSibling() { const p = this.parentElement; if (!p) return null; return p.children[p.children.indexOf(this) + 1] || null; }
    removeChild(child) { this.children.splice(this.children.indexOf(child), 1); child.parentElement = null; return child; }
    insertBefore(child, before) {
        if (child.parentElement) child.parentElement.removeChild(child);
        child.parentElement = this;
        const i = before ? this.children.indexOf(before) : -1;
        if (i < 0) this.children.push(child); else this.children.splice(i, 0, child);
        return child;
    }
    cloneNode() { const c = new Element(this.tagName.toLowerCase(), this.attributes); this.children.forEach((k) => c.appendChild(k.cloneNode())); return c; }
    closest(selector) { for (let n = this; n; n = n.parentElement) if (matches(n, selector)) return n; return null; }
}

function simple(element, part) {
    const re = /^([a-z]+)?((?:#[\w-]+|\[[\w-]+(?:="[^"]*")?\])*)$/i;
    const m = re.exec(part);
    if (!m)
        return false;
    if (m[1] && element.tagName !== m[1].toUpperCase())
        return false;
    const rest = m[2] || '';
    for (const piece of rest.match(/#[\w-]+|\[[^\]]+\]/g) || []) {
        if (piece[0] === '#') {
            if (element.id !== piece.slice(1)) return false;
            continue;
        }
        const [, name, value] = /^\[([\w-]+)(?:="([^"]*)")?\]$/.exec(piece);
        if (!element.hasAttribute(name)) return false;
        if (value !== undefined && element.getAttribute(name) !== value) return false;
    }
    return true;
}

function matches(element, selector) {
    const parts = selector.trim().split(/\s+/);
    if (!simple(element, parts[parts.length - 1]))
        return false;
    let n = element.parentElement;
    for (let i = parts.length - 2; i >= 0; --i) {
        while (n && !simple(n, parts[i])) n = n.parentElement;
        if (!n) return false;
        n = n.parentElement;
    }
    return true;
}

// whatsapp on a computer window of 1100 by 800: the rail, the list and the chat side by side, contact info at the right
function page(withChat, withInfo) {
    const html = new Element('html', {}, { left: 0, top: 0, width: 1100, height: 800 });
    const head = html.appendChild(new Element('head'));
    const body = html.appendChild(new Element('body', {}, { left: 0, top: 0, width: 1100, height: 800 }));
    const app = body.appendChild(new Element('div', { id: 'app' }, { left: 0, top: 0, width: 1100, height: 800 }));
    const shell = app.appendChild(new Element('div', {}, { left: 0, top: 0, width: 1100, height: 800 }));
    const rail = shell.appendChild(new Element('header', {}, { left: 0, top: 0, width: 64, height: 800 }));
    for (const label of ['Chats', 'Status', 'Channels', 'Calls', 'Profile']) {
        const button = rail.appendChild(new Element('button', { 'aria-label': label }));
        button.appendChild(new Element(label === 'Profile' ? 'img' : 'svg'));
        if (label === 'Chats') button.setAttribute('aria-pressed', 'true');
    }
    const outer = shell.appendChild(new Element('div', {}, { left: 64, top: 0, width: 1036, height: 800 }));
    const row = outer.appendChild(new Element('div', {}, { left: 64, top: 0, width: 1036, height: 800 }));
    const sideColumn = row.appendChild(new Element('div', {}, { left: 64, top: 0, width: 400, height: 800 }));
    sideColumn.appendChild(new Element('div', { id: 'side' }, { left: 64, top: 0, width: 400, height: 800 }));
    const mainColumn = row.appendChild(new Element('div', {}, { left: 464, top: 0, width: withInfo ? 336 : 636, height: 800 }));
    if (withChat) {
        const main = mainColumn.appendChild(new Element('div', { id: 'main' }, { left: 464, top: 0, width: 636, height: 800 }));
        const header = main.appendChild(new Element('header', {}, { left: 464, top: 0, width: 636, height: 59 }));
        header.appendChild(new Element('div', { role: 'button' }));
    }
    if (withInfo)
        row.appendChild(new Element('div', {}, { left: 800, top: 0, width: 300, height: 800 }));
    return { html, head, body, row, sideColumn, mainColumn };
}

function run(doc) {
    const frames = [];
    const documentObject = {
        documentElement: doc.html,
        get head() { return doc.head; },
        get body() { return doc.body; },
        title: 'WhatsApp',
        adoptedStyleSheets: [],
        activeElement: null,
        getElementById: (id) => doc.html.querySelector('#' + id),
        querySelector: (s) => doc.html.querySelector(s),
        querySelectorAll: (s) => doc.html.querySelectorAll(s),
        createElement: (tag) => new Element(tag),
        createElementNS: (ns, tag) => new Element(tag),
        addEventListener() {},
        dispatchEvent() { return true; },
    };
    class CSSStyleSheet { replaceSync(text) { this.text = text; } }
    function Document() {}
    Document.prototype.hasFocus = function () { return true; };
    const window = { innerWidth: 1100, innerHeight: 800, addEventListener() {} };
    const context = {
        window, document: documentObject, Document, CSSStyleSheet,
        MutationObserver: class { observe() {} },
        KeyboardEvent: class { constructor(type) { this.type = type; } },
        requestAnimationFrame: (fn) => frames.push(fn),
        setTimeout: () => 0,
        setInterval: () => 0,
        clearInterval() {},
        Navigator: function Navigator() {},
    };
    vm.runInNewContext(source, context);
    while (frames.length)
        frames.shift()();
    return { context, documentObject };
}

let failures = 0;
function check(name, body) {
    try {
        body();
    } catch (error) {
        failures += 1;
        console.error('FAIL ' + name + ': ' + error.message);
    }
}

check('metadata', () => {
    const block = /\/\/ ==UserScript==([\s\S]*?)\/\/ ==\/UserScript==/.exec(source);
    assert.ok(block, 'no metadata block');
    assert.match(block[1], /@name\s+\S/);
    assert.match(block[1], /@match\s+https:\/\/web\.whatsapp\.com\/\*/);
    assert.match(block[1], /@run-at\s+document-start/);
    assert.match(block[1], /@grant\s+none/);
});

check('the download script', () => {
    const downloads = fs.readFileSync(path.join(__dirname, '..', 'wa', 'whatsapp-downloads.user.js'), 'utf8');
    const block = /\/\/ ==UserScript==([\s\S]*?)\/\/ ==\/UserScript==/.exec(downloads)[1];
    assert.match(block, /@grant\s+GM_setValue/);
    assert.match(block, /@match\s+https:\/\/web\.whatsapp\.com\/\*/);
    // a file posted by the page becomes pieces and a done value of at most 256 KB each
    const values = {};
    let listener = null;
    class FileReader { readAsDataURL(blob) { this.result = 'data:' + blob.type + ';base64,' + blob.text; this.onload(); } }
    vm.runInNewContext(downloads, {
        window: { addEventListener: (type, fn) => { listener = fn; } },
        FileReader, GM_setValue: (k, v) => { values[k] = v; }, GM_getValue: () => undefined,
    });
    listener({ data: { yozorwaDownload: true, name: 'photo.jpg', blob: { size: 400000, type: 'image/jpeg', text: 'A'.repeat(400000) } } });
    const done = Object.keys(values).find((k) => k.endsWith(':done'));
    assert.ok(done, 'no done value');
    assert.strictEqual(values[done].count, 3);
    assert.strictEqual(values[done].name, 'photo.jpg');
    const token = done.slice(3, -5);
    assert.strictEqual([0, 1, 2].map((i) => values['dl:' + token + ':' + i]).join(''), 'A'.repeat(400000));
    Object.keys(values).forEach((k) => assert.ok(JSON.stringify(values[k]).length < 256 * 1024));
});

check('the list alone marks the row, the list and the rail', () => {
    const doc = page(false, false);
    const { documentObject } = run(doc);
    assert.strictEqual(doc.row.getAttribute('data-yz'), 'row');
    assert.strictEqual(doc.sideColumn.getAttribute('data-yz'), 'side');
    assert.strictEqual(doc.mainColumn.getAttribute('data-yz'), 'main');
    assert.strictEqual(doc.html.querySelector('header').getAttribute('data-yz'), 'rail');
    assert.ok(!doc.html.hasAttribute('data-yz-chat'));
    assert.strictEqual(documentObject.adoptedStyleSheets.length, 1, 'the style sheet is adopted');
});

check('the buttons of the rail as tabs in the list', () => {
    const doc = page(false, false);
    run(doc);
    const tabs = doc.sideColumn.querySelector('#yz-tabs');
    assert.ok(tabs, 'the tabs are in the list column');
    assert.deepStrictEqual(tabs.children.map((t) => t.children[1].textContent), ['Chats', 'Status', 'Channels', 'Calls']);
    assert.ok(tabs.children[0].hasAttribute('data-active'));
    let clicked = false;
    doc.html.querySelector('button[aria-label="Calls"]').addEventListener('click', () => { clicked = true; });
    tabs.children[3].click();
    assert.ok(clicked, 'a tab clicks its rail button');
});

check('an open chat with contact info', () => {
    const doc = page(true, true);
    run(doc);
    assert.ok(doc.html.hasAttribute('data-yz-chat'));
    assert.strictEqual(doc.mainColumn.getAttribute('data-yz'), 'main');
    assert.strictEqual(doc.row.children[2].getAttribute('data-yz'), 'extra');
    assert.ok(doc.body.querySelector('#yz-back'), 'the back button is there');
});

check('hidden state', () => {
    const doc = page(false, false);
    const { context } = run(doc);
    const proto = context.Document.prototype;
    const fake = Object.create(proto);
    assert.strictEqual(Object.getOwnPropertyDescriptor(proto, 'hidden').get.call(fake), false);
    doc.html.setAttribute('data-yz-hidden', '1');
    assert.strictEqual(Object.getOwnPropertyDescriptor(proto, 'hidden').get.call(fake), true);
    assert.strictEqual(Object.getOwnPropertyDescriptor(proto, 'visibilityState').get.call(fake), 'hidden');
    assert.strictEqual(proto.hasFocus.call(fake), false);
});

check('ancestors lose their minimum width', () => {
    const doc = page(false, false);
    run(doc);
    assert.strictEqual(doc.row.parentElement.style.props['min-width'], '0');
});

if (failures)
    process.exit(1);
console.log('wa user script: metadata, columns, chat mode, back button and hidden state as the app expects');
