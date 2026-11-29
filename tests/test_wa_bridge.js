// the bridge of the whatsapp fork without a browser: the script as WAEngine.m sends it (the library, then one call in
// the try wrapper) must give a json text, the copy line of a message must parse, and an empty or foreign document
// must give a phase and no error. the selectors themselves are checked against the live page on a phone
'use strict';

const fs = require('fs');
const path = require('path');
const vm = require('vm');
const assert = require('assert');

const library = fs.readFileSync(path.join(__dirname, '..', 'wa', 'wa-bridge.js'), 'utf8');

function documentWith(text, present) {
    const element = { getAttribute: () => '', querySelector: () => null, querySelectorAll: () => [] };
    return {
        title: 'WhatsApp',
        body: { innerText: text },
        querySelector: (selector) => (present && present.some((p) => selector.indexOf(p) >= 0) ? element : null),
        querySelectorAll: () => [],
        createTreeWalker: () => ({ nextNode: () => null }),
    };
}

// the wrapper of WAEngine.m (call:completion:)
function run(document, expression) {
    const script = library + '\n(function(){try{return JSON.stringify(' + expression + ');}catch(e){return JSON.stringify({error:String(e)});}})()';
    const context = { document, window: { innerWidth: 1100, innerHeight: 1800 }, NodeFilter: { SHOW_TEXT: 4 }, getComputedStyle: () => ({}) };
    const answer = vm.runInNewContext(script, context);
    assert.strictEqual(typeof answer, 'string', expression + ' gave no text');
    return JSON.parse(answer);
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

check('empty document is loading', () => {
    assert.deepStrictEqual(run(documentWith(''), 'WA.snapshot({chats:true})'), { phase: 'loading', title: 'WhatsApp' });
});
check('unsupported browser page', () => {
    assert.strictEqual(run(documentWith('WhatsApp works with Google Chrome 60 and newer'), 'WA.snapshot({})').phase, 'unsupported');
});
check('syncing', () => {
    assert.strictEqual(run(documentWith('Loading your chats [42%]'), 'WA.snapshot({})').phase, 'syncing');
});
check('login code', () => {
    const answer = run(documentWith('', ['[data-ref]']), 'WA.snapshot({knownRef:"x"})');
    assert.strictEqual(answer.phase, 'qr');
    assert.ok(answer.qr && typeof answer.qr.ref === 'string');
});
check('linked: side bar present, no chat open', () => {
    const answer = run(documentWith('', ['#pane-side']), 'WA.snapshot({chats:true,messages:true})');
    assert.strictEqual(answer.phase, 'ready');
    assert.strictEqual(answer.open, '');
    assert.strictEqual(answer.chat, null);
});
check('actions answer without a page', () => {
    for (const call of ['WA.chatTarget("Anna",0)', 'WA.clickChat("Anna")', 'WA.composer()', 'WA.composerText()', 'WA.sendTarget()',
        'WA.clickSend()', 'WA.older()', 'WA.newest()', 'WA.moreChats()', 'WA.chatsTop()', 'WA.reloadQR()', 'WA.image("x",480)']) {
        const answer = run(documentWith(''), call);
        assert.ok(!answer.error, call + ': ' + answer.error);
        assert.strictEqual(answer.ok, false, call);
    }
    assert.strictEqual(run(documentWith(''), 'WA.logOutStep()').step, 'none');
    assert.strictEqual(run(documentWith(''), 'WA.closeChat()').ok, true);
});
check('copy line of a message', () => {
    assert.deepStrictEqual(run(documentWith(''), 'WA.parseMeta("[10:21, 1/2/2026] Anna Maria: ")'),
        { time: '10:21', date: '1/2/2026', sender: 'Anna Maria' });
    assert.deepStrictEqual(run(documentWith(''), 'WA.parseMeta("[9:05 PM, 11/29/2026] +49 151 2345678: ")'),
        { time: '9:05 PM', date: '11/29/2026', sender: '+49 151 2345678' });
    assert.deepStrictEqual(run(documentWith(''), 'WA.parseMeta("")'), { time: '', date: '', sender: '' });
    assert.deepStrictEqual(run(documentWith(''), 'WA.parseMeta("no brackets")'), { time: '', date: '', sender: '' });
});
check('a throwing call becomes an error answer', () => {
    assert.ok(run(documentWith(''), 'WA.nothing()').error);
});

if (failures) {
    process.exit(1);
}
console.log('wa bridge: snapshot, actions and the copy line parse as the engine expects');
