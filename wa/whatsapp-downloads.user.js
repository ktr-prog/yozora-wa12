// ==UserScript==
// @name         YozorWA downloads
// @namespace    yozorwa
// @version      1
// @description  the files whatsapp web downloads, handed to the app for Files
// @match        https://web.whatsapp.com/*
// @run-at       document-start
// @grant        GM_setValue
// @grant        GM_getValue
// @noframes
// ==/UserScript==

// runs in the world of the user scripts, where GM_setValue writes into the library of the engine. whatsapp-phone.user.js
// (in the page) posts { yozorwaDownload: true, name, blob, folder } for each file whatsapp downloads and each picture the
// person sees; this keeps the file as base64 in values "dl:<token>:<n>" and then "dl:<token>:done" = { name, type, count,
// folder }. the app (WAEngine.m) reads the values,
// writes Documents/Downloads/<name> and deletes them. a value holds at most 256 KB of json text
(function () {
    'use strict';
    var CHUNK = 180000;
    // the short hashes of the pictures the app already keeps (written by the app at each launch), and those handed over since
    var saved = {};
    try {
        var known = GM_getValue('saved', []);
        (Array.isArray(known) ? known : []).forEach(function (hash) { saved[hash] = true; });
    } catch (e) {}
    window.addEventListener('message', function (event) {
        var data = event.data;
        if (!data || data.yozorwaDownload !== true || !data.blob || typeof data.blob.size !== 'number')
            return;
        if (data.hash) {
            if (saved[data.hash])
                return;
            saved[data.hash] = true;
        }
        var reader = new FileReader();
        reader.onload = function () {
            var address = String(reader.result || '');
            var base64 = address.slice(address.indexOf(',') + 1);
            var token = Date.now().toString(36) + Math.random().toString(36).slice(2, 7);
            var count = Math.max(1, Math.ceil(base64.length / CHUNK));
            for (var i = 0; i < count; ++i)
                GM_setValue('dl:' + token + ':' + i, base64.slice(i * CHUNK, (i + 1) * CHUNK));
            GM_setValue('dl:' + token + ':done', { name: String(data.name || ''), type: String(data.blob.type || ''), count: count,
                                                   folder: data.folder === 'Pictures' ? 'Pictures' : 'Downloads' });
        };
        reader.readAsDataURL(data.blob);
    });
})();
