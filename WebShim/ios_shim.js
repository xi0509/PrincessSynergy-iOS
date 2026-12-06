/*!
 * ios_shim.js — RPG Maker MV 的 iOS / Safari 适配层
 * 由 scripts/prepare_game.py 注入到 index.html：
 *   位置在 js/main.js 之后、window.onload (SceneManager.run) 之前，
 *   所以这里做的所有 monkey patch 都会先于游戏启动生效。
 *
 * 主要职责：
 *   1. 音频   ：统一扩展名 .m4a（Ogg Vorbis 在 iOS 上无法解码），关掉运行时解密
 *   2. 音频解锁：iOS 必须在真实用户手势里 resume AudioContext，否则全程静音
 *   3. 存档   ：localStorage 为主 + 同步 XHR 镜像到 App 的 Documents/Save（断电不丢档）
 *   4. 输入   ：两指点击 = 右键（MV 原生支持）；工具条可合成 S / A / Shift / Esc / 右键
 *   5. 显示   ：禁双指缩放、禁长按菜单、禁橡皮筋、横屏提示
 *   6. 诊断   ：JS 报错可视化（设备上没有控制台）、日志转发到原生
 *
 * 可在 index.html 之前用 window.PS_OPTIONS = {...} 覆盖默认项。
 */
(function () {
    'use strict';

    var PS = window.PS = window.PS || {};
    PS.version = '1.0.0';

    var UA = navigator.userAgent || '';
    PS.isIOS = /iPad|iPhone|iPod/.test(UA) ||
        (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
    PS.hasNative = !!(window.PSNative && typeof window.PSNative === 'object');

    var opts = PS.opts = Object.assign({
        startGate: true,        // 启动时的"轻触开始"遮罩（解锁音频）
        preventScroll: true,    // 禁掉页面滚动/缩放
        synthHover: true,       // 把 touchmove 合成为 mousemove（很多插件靠鼠标坐标做提示）
        saveMirror: true,       // 存档镜像到原生 Documents/Save
        fontFace: '"PingFang SC","Hiragino Sans GB","Heiti SC","Source Han Sans SC",GameFont,sans-serif',
        debug: false,           // 屏幕左下角显示日志开关
        pad: true,              // 常驻虚拟手柄（半透明方向盘 + 按钮）
        padOpacity: 0.92,       // 手柄常态不透明度
        padIdleMs: 4000,        // 空闲多久后自动变淡
        padDeadZone: 0.30,      // 方向盘中心死区占半径比例
        haptic: true            // 按键反馈（需原生桥）
    }, window.PS_OPTIONS || {});

    /* ================================================================== *
     * 0. 通用工具
     * ================================================================== */
    function post(msg) {
        try {
            if (window.PSNative && typeof window.PSNative.post === 'function') {
                window.PSNative.post(msg);
            } else if (window.webkit && window.webkit.messageHandlers &&
                       window.webkit.messageHandlers.psNative) {
                window.webkit.messageHandlers.psNative.postMessage(msg);
            }
        } catch (e) { /* 纯 Safari 下没有桥，忽略 */ }
    }
    PS.post = post;

    PS.logs = [];
    function log() {
        var args = Array.prototype.slice.call(arguments);
        var line = args.map(function (a) {
            try { return typeof a === 'string' ? a : JSON.stringify(a); } catch (e) { return String(a); }
        }).join(' ');
        PS.logs.push(line);
        if (PS.logs.length > 300) PS.logs.shift();
        if (opts.debug) paintLog(line);
        post({ cmd: 'log', line: line });
    }
    PS.log = log;

    var _console = { log: console.log, warn: console.warn, error: console.error };
    console.log = function () { _console.log.apply(console, arguments); log.apply(null, arguments); };
    console.error = function () { _console.error.apply(console, arguments); log.apply(null, arguments); };

    function el(tag, id, css) {
        var e = document.createElement(tag);
        if (id) e.id = id;
        if (css) e.style.cssText = css;
        return e;
    }

    /* ================================================================== *
     * 1. 音频扩展名 / 解密开关
     * ================================================================== */
    function patchAudio() {
        if (typeof AudioManager !== 'undefined' && AudioManager.audioFileExt) {
            // 处理后的资源全部是 AAC(.m4a)；桌面浏览器也能播，所以不区分平台
            AudioManager.audioFileExt = function () { return '.m4a'; };
        }
        if (typeof Decrypter !== 'undefined') {
            Decrypter.hasEncryptedAudio = false;
            Decrypter.hasEncryptedImages = false;
        }
        log('[shim] audio ext → .m4a');
    }

    /* ================================================================== *
     * 2. 音频解锁（iOS 关键路径）
     * ================================================================== */
    function unlockAudio() {
        try {
            var ctx = window.WebAudio && WebAudio._context;
            if (!ctx) { log('[shim] no WebAudio context yet'); return false; }
            if (ctx.state !== 'running') {
                var p = ctx.resume();
                if (p && p.catch) p.catch(function () { /* 无手势时会被拒绝 */ });
            }
            // iOS 需要一次真实的源节点播放才算彻底解锁
            var buf = ctx.createBuffer(1, 1, 22050);
            var src = ctx.createBufferSource();
            src.buffer = buf;
            src.connect(ctx.destination);
            src.start(0);
            log('[shim] audio unlocked, state=' + ctx.state);
            return true;
        } catch (e) {
            log('[shim] unlock failed: ' + e);
            return false;
        }
    }
    PS.unlockAudio = unlockAudio;

    function resumeBgmLater() {
        setTimeout(function () {
            try {
                if (typeof AudioManager === 'undefined' || !AudioManager._currentBgm) return;
                if (!AudioManager.isBgmPlaying()) AudioManager.replayBgm(AudioManager._currentBgm);
            } catch (e) { /* ignore */ }
        }, 400);
    }

    function installStartGate() {
        if (!opts.startGate) return;
        function mount() {
            if (document.getElementById('ps-start-gate')) return;
            var gate = el('div', 'ps-start-gate');
            gate.innerHTML =
                '<div class="ps-gate-inner">' +
                '  <div class="ps-gate-title">PRINCESS SYNERGY</div>' +
                '  <div class="ps-gate-hint">轻触屏幕开始</div>' +
                '  <div class="ps-gate-note">触摸后才会播放声音</div>' +
                '</div>';
            (document.body || document.documentElement).appendChild(gate);
            var done = false;
            function go(ev) {
                if (done) return;
                done = true;
                if (ev && ev.cancelable) ev.preventDefault();
                unlockAudio();
                gate.classList.add('ps-gate-out');
                setTimeout(function () { gate.remove(); resumeBgmLater(); }, 260);
                document.removeEventListener('touchend', go, true);
                document.removeEventListener('click', go, true);
                PS.onStarted && PS.onStarted();
            }
            document.addEventListener('touchend', go, true);
            document.addEventListener('click', go, true);
        }
        if (document.body) mount();
        else document.addEventListener('DOMContentLoaded', mount);
    }

    /* ================================================================== *
     * 3. 存档：localStorage + 原生文件镜像（与 PC 版 save/*.rpgsave 完全同格式）
     * ================================================================== */
    var saveCache = {};        // name → 是否存在
    var httpOK = null;         // null=未知 true/false

    /** MV 1.6 的存档文件名规则，见 rpg_managers.js / StorageManager.localFilePath */
    function mvFileName(id) {
        if (id < 0) return 'config.rpgsave';
        if (id === 0) return 'global.rpgsave';
        return 'file' + id + '.rpgsave';
    }

    /** 文件名 → localStorage 键，见 StorageManager.webStorageKey */
    function webKeyFromFile(name) {
        if (name === 'config.rpgsave') return 'RPG Config';
        if (name === 'global.rpgsave') return 'RPG Global';
        var m = /^file(\d+)\.rpgsave$/.exec(name);
        return m ? 'RPG File' + m[1] : null;
    }

    function apiBase() {
        return (window.PSNative && window.PSNative.saveBase) || '/__save';
    }

    function syncXhr(method, url, body) {
        var x = new XMLHttpRequest();
        try { x.open(method, url, false); } catch (e) { return { status: 0, text: '' }; }
        if (method === 'POST') x.setRequestHeader('Content-Type', 'text/plain;charset=utf-8');
        try { x.send(body == null ? null : body); } catch (e) { return { status: 0, text: '' }; }
        return { status: x.status, text: x.responseText || '' };
    }

    function saveUrl(name) { return apiBase() + '/' + encodeURIComponent(name); }

    /** 把一份存档写到 Documents/Save/<name>，内容是 LZString 压缩后的文本 */
    function mirrorSave(name, json) {
        if (!opts.saveMirror || httpOK === false) return false;
        try {
            var r = syncXhr('POST', saveUrl(name), LZString.compressToBase64(json));
            if (r.status === 200) { httpOK = true; saveCache[name] = true; return true; }
            if (httpOK === null) httpOK = false;
        } catch (e) { log('[shim] 文件镜像写入失败: ' + e); }
        return false;
    }

    function mirrorLoad(name) {
        if (!opts.saveMirror || httpOK === false) return null;
        try {
            var r = syncXhr('GET', saveUrl(name));
            if (r.status === 200 && r.text) { httpOK = true; return LZString.decompressFromBase64(r.text); }
            if (r.status === 404) { httpOK = true; saveCache[name] = false; return null; }
            if (httpOK === null) httpOK = false;
        } catch (e) { /* ignore */ }
        return null;
    }

    function mirrorExists(name) {
        if (!opts.saveMirror || httpOK === false) return false;
        if (Object.prototype.hasOwnProperty.call(saveCache, name)) return saveCache[name];
        try {
            var r = syncXhr('HEAD', saveUrl(name));
            if (r.status === 200 || r.status === 204) { httpOK = true; saveCache[name] = true; return true; }
            if (r.status === 404) { httpOK = true; saveCache[name] = false; return false; }
            if (httpOK === null) httpOK = false;
        } catch (e) { /* ignore */ }
        return false;
    }

    function mirrorDelete(name) {
        try { syncXhr('DELETE', saveUrl(name)); } catch (e) { /* ignore */ }
        delete saveCache[name];
    }

    function patchStorage() {
        var SM = window.StorageManager;
        if (!SM) { log('[shim] StorageManager 缺失'); return; }

        var _save = SM.saveToWebStorage;
        var _load = SM.loadFromWebStorage;
        var _exists = SM.webStorageExists;
        var _remove = SM.removeWebStorage;

        // 主路径仍是 localStorage（MV web 分支），文件镜像只做兜底/互导
        SM.saveToWebStorage = function (id, json) {
            var quotaError = null;
            try {
                _save.call(SM, id, json);
            } catch (e) {
                quotaError = e;
                log('[shim] localStorage 写满，改走文件镜像');
            }
            var mirrored = mirrorSave(mvFileName(id), json);
            if (quotaError && !mirrored) throw quotaError;
        };
        SM.loadFromWebStorage = function (id) {
            var v = null;
            try { v = _load.call(SM, id); } catch (e) { /* ignore */ }
            if (v !== null && v !== undefined) return v;
            return mirrorLoad(mvFileName(id));
        };
        SM.webStorageExists = function (id) {
            var exists = false;
            try { exists = !!_exists.call(SM, id); } catch (e) { /* ignore */ }
            return exists || mirrorExists(mvFileName(id));
        };
        SM.removeWebStorage = function (id) {
            try { _remove.call(SM, id); } catch (e) { /* ignore */ }
            mirrorDelete(mvFileName(id));
        };

        // 强制走 web 分支，避免 require('fs') 在 WKWebView 里直接抛错
        SM.isLocalMode = function () { return false; };
        log('[shim] 存档接口已接管');
    }

    /** 启动时把 Documents/Save 里的存档灌进 localStorage（PC 存档可整目录拷进来） */
    function importSavesFromFiles() {
        if (!opts.saveMirror) return;
        var list = syncXhr('GET', apiBase() + '/__list');
        if (list.status !== 200) {
            if (httpOK === null) httpOK = (list.status !== 0);
            return;
        }
        httpOK = true;
        var names = [];
        try { names = JSON.parse(list.text) || []; } catch (e) { return; }
        var imported = 0;
        for (var i = 0; i < names.length; i++) {
            var key = webKeyFromFile(names[i]);
            if (!key) continue;
            try { if (localStorage.getItem(key) !== null) continue; } catch (e) { continue; }
            var raw = syncXhr('GET', saveUrl(names[i]));
            if (raw.status !== 200 || !raw.text) continue;
            try { localStorage.setItem(key, raw.text); imported++; } catch (e) { /* quota */ }
        }
        if (imported > 0) log('[shim] 从文件导入 ' + imported + ' 个存档');
    }

    /** 启动时探测原生存档接口是否可用 */
    function probeStorage() {
        try {
            var x = new XMLHttpRequest();
            x.open('GET', apiBase() + '/__ping', true);
            x.timeout = 1500;
            x.onload = function () { httpOK = x.status === 200; log('[shim] 存档接口: ' + x.status); };
            x.onerror = function () { httpOK = false; };
            x.ontimeout = function () { httpOK = false; };
            x.send(null);
        } catch (e) { httpOK = false; }
    }

    /* ================================================================== *
     * 4. 显示 / 触摸保护
     * ================================================================== */
    function patchFont() {
        if (typeof Window_Base === 'undefined') return;
        var face = opts.fontFace;
        Window_Base.prototype.standardFontFace = function () { return face; };
        if (typeof Game_System !== 'undefined') {
            Game_System.prototype.isChinese = function () { return true; };
        }
    }

    function installTouchGuards() {
        var stop = function (e) { if (e.cancelable) e.preventDefault(); };
        ['gesturestart', 'gesturechange', 'gestureend'].forEach(function (t) {
            document.addEventListener(t, stop, { passive: false });
        });
        if (opts.preventScroll) {
            document.addEventListener('touchmove', stop, { passive: false });
        }
        document.addEventListener('dblclick', stop, { passive: false });
        document.addEventListener('contextmenu', function (e) {
            // 游戏自己的 UI 右键由 MV 处理，浏览器菜单一律干掉
            if (e.cancelable) e.preventDefault();
            return false;
        }, false);
        // 双击放大
        var lastTouch = 0;
        document.addEventListener('touchend', function (e) {
            var now = Date.now();
            if (now - lastTouch < 300 && e.cancelable) e.preventDefault();
            lastTouch = now;
        }, false);
    }

    function installHoverSynthesis() {
        if (!opts.synthHover) return;
        var pending = null;
        document.addEventListener('touchmove', function (e) {
            if (!e.touches || !e.touches.length) return;
            var t = e.touches[0];
            if (pending) return;
            pending = requestAnimationFrame(function () {
                pending = null;
                try {
                    var ev = new MouseEvent('mousemove', {
                        bubbles: true, cancelable: true, view: window,
                        clientX: t.clientX, clientY: t.clientY, buttons: 0
                    });
                    (Graphics && Graphics._canvas || document.body).dispatchEvent(ev);
                } catch (err) { /* ignore */ }
            });
        }, { passive: false });
    }

    /* ================================================================== *
     * 5. 输入桥（工具条用）
     * ================================================================== */
    function keyEvent(type, keyCode) {
        var ev;
        try {
            ev = new KeyboardEvent(type, { bubbles: true, cancelable: true });
        } catch (e) {
            ev = document.createEvent('Event');
            ev.initEvent(type, true, true);
        }
        // KeyboardEvent 构造器不允许写 keyCode，这里强行覆盖读取值
        Object.defineProperty(ev, 'keyCode', { get: function () { return keyCode; } });
        Object.defineProperty(ev, 'which', { get: function () { return keyCode; } });
        return ev;
    }

    PS.keyDown = function (keyCode) { document.dispatchEvent(keyEvent('keydown', keyCode)); };
    PS.keyUp = function (keyCode) { document.dispatchEvent(keyEvent('keyup', keyCode)); };
    PS.press = function (keyCode, holdMs) {
        PS.keyDown(keyCode);
        setTimeout(function () { PS.keyUp(keyCode); }, holdMs || 80);
    };
    PS.holdKey = function (keyCode, ms) {
        PS.keyDown(keyCode);
        setTimeout(function () { PS.keyUp(keyCode); }, ms);
    };

    /** 右键 = MV 的 cancel：两指点击是原生等价操作，这里是工具条兜底 */
    PS.rightClick = function (x, y) {
        var canvas = (window.Graphics && Graphics._canvas) || document.querySelector('canvas') || document.body;
        var r = canvas.getBoundingClientRect();
        var cx = (x == null) ? r.left + r.width / 2 : x;
        var cy = (y == null) ? r.top + r.height / 2 : y;
        var base = {
            bubbles: true, cancelable: true, view: window,
            clientX: cx, clientY: cy, button: 2, buttons: 2
        };
        try {
            canvas.dispatchEvent(new MouseEvent('mousedown', base));
            var up = Object.assign({}, base, { buttons: 0 });
            canvas.dispatchEvent(new MouseEvent('mouseup', up));
        } catch (e) { log('[shim] rightClick failed: ' + e); }
    };

    /** 给工具条用的一组语义动作 */
    PS.actions = {
        rightClick: function () { PS.rightClick(); },
        ok: function () { PS.press(13); },
        menu: function () { PS.rightClick(); },          // 地图上右键就是菜单
        skip: function () { PS.holdKey(83, 400); },      // S（JsScript38Set 跳过键）
        auto: function () { PS.press(65); },             // A（JsScript38Set 自动键）
        backlog: function () { PS.press(16); },          // Shift（JsScript218Set 日志键）
        cancel: function () { PS.press(27); },
        toggleUi: function () { PS.rightClick(); }
    };

    /* ================================================================== *
     * 5.5 虚拟手柄：常驻半透明方向盘 + 按钮浮层
     *
     * 设计要点：
     *  1) TouchInput 的监听全部挂在 document 上，所以手柄每个控件都要
     *     stopPropagation + preventDefault，否则按一下按钮会被当成点画面。
     *  2) 方向键按住不放 = 持续 keydown，MV 用 Input.isPressed() 轮询，
     *     天然支持连续行走；松手才 keyup。
     *  3) 8 扇区吸附，斜向同时按两个方向键。
     *  4) 空闲 4 秒自动降透明度，触摸立刻恢复。
     * ================================================================== */
    var DIR_KEY = { up: 38, right: 39, down: 40, left: 37 };
    var dirState = { up: false, right: false, down: false, left: false };

    function setDir(name, on) {
        if (dirState[name] === on) return;
        dirState[name] = on;
        if (on) PS.keyDown(DIR_KEY[name]); else PS.keyUp(DIR_KEY[name]);
    }

    function clearDirs() {
        for (var k in dirState) { if (dirState[k]) setDir(k, false); }
    }

    /** 把偏移量换算成 1~2 个方向键 */
    function applyVector(dx, dy, radius) {
        var dist = Math.sqrt(dx * dx + dy * dy);
        if (dist < radius * (opts.padDeadZone || 0.30)) { clearDirs(); return; }
        var idx = Math.round(Math.atan2(dy, dx) * 180 / Math.PI / 45); // -4..4
        var want = { up: false, right: false, down: false, left: false };
        if (idx === 0) { want.right = true; }
        else if (idx === 1) { want.right = true; want.down = true; }
        else if (idx === 2) { want.down = true; }
        else if (idx === 3) { want.left = true; want.down = true; }
        else if (idx === 4 || idx === -4) { want.left = true; }
        else if (idx === -1) { want.right = true; want.up = true; }
        else if (idx === -2) { want.up = true; }
        else if (idx === -3) { want.left = true; want.up = true; }
        for (var k in want) { setDir(k, want[k]); }
    }

    function installPad() {
        if (!opts.pad) return;
        if (!document.body) { setTimeout(installPad, 60); return; }
        if (document.getElementById('ps-pad')) return;

        var pad = el('div', 'ps-pad', '');
        pad.className = 'ps-pad ps-pad-off';
        pad.innerHTML =
            '<div class="ps-pad-dpad">' +
            '  <span class="ps-pad-arrow ps-pad-arrow-up">▲</span>' +
            '  <span class="ps-pad-arrow ps-pad-arrow-down">▼</span>' +
            '  <span class="ps-pad-arrow ps-pad-arrow-left">◀</span>' +
            '  <span class="ps-pad-arrow ps-pad-arrow-right">▶</span>' +
            '  <span class="ps-pad-knob"></span>' +
            '</div>' +
            '<div class="ps-pad-btns">' +
            '  <button type="button" class="ps-pad-btn" data-act="skip">SKIP<small>跳過</small></button>' +
            '  <button type="button" class="ps-pad-btn" data-act="auto">AUTO<small>自動</small></button>' +
            '  <button type="button" class="ps-pad-btn" data-act="log">LOG<small>日誌</small></button>' +
            '  <button type="button" class="ps-pad-btn" data-act="cancel">✕<small>取消</small></button>' +
            '  <button type="button" class="ps-pad-btn" data-act="menu">≡<small>選單</small></button>' +
            '  <button type="button" class="ps-pad-btn ps-pad-b-ok" data-act="ok">確<small>確定</small></button>' +
            '</div>';
        document.body.appendChild(pad);

        /** 阻断向 document 冒泡：否则 TouchInput 会把按下当成点画面 */
        function swallow(ev) {
            ev.stopPropagation();
            if (ev.cancelable) ev.preventDefault();
        }

        var baseOpacity = opts.padOpacity || 0.92;
        var idleOpacity = 0.42;

        /* ---------------- 方向盘 ---------------- */
        var dpad = pad.querySelector('.ps-pad-dpad');
        var knob = pad.querySelector('.ps-pad-knob');
        var activeId = null;      // 触摸 identifier 或 'mouse'

        function pointFromTouch(t) {
            var r = dpad.getBoundingClientRect();
            return {
                dx: t.clientX - (r.left + r.width / 2),
                dy: t.clientY - (r.top + r.height / 2),
                r: Math.min(r.width, r.height) / 2
            };
        }

        function applyPoint(p) {
            applyVector(p.dx, p.dy, p.r);
            var lim = p.r * 0.58;
            var len = Math.sqrt(p.dx * p.dx + p.dy * p.dy) || 1;
            var s = Math.min(1, lim / len);
            knob.style.transform = 'translate(' + (p.dx * s).toFixed(1) + 'px,' + (p.dy * s).toFixed(1) + 'px)';
        }

        function releaseKnob() {
            clearDirs();
            knob.style.transform = 'translate(0,0)';
        }

        function onTouchStart(ev) {
            swallow(ev);
            var t = ev.changedTouches && ev.changedTouches[0];
            if (!t) return;
            activeId = t.identifier;
            applyPoint(pointFromTouch(t));
            wake();
        }

        function onTouchMove(ev) {
            if (activeId === null) return;
            swallow(ev);
            var list = ev.changedTouches || [];
            for (var i = 0; i < list.length; i++) {
                if (list[i].identifier === activeId) { applyPoint(pointFromTouch(list[i])); return; }
            }
        }

        function onTouchEnd(ev) {
            if (activeId === null) return;
            swallow(ev);
            var list = ev.changedTouches || [];
            for (var i = 0; i < list.length; i++) {
                if (list[i].identifier === activeId) { activeId = null; releaseKnob(); wake(); return; }
            }
        }

        dpad.addEventListener('touchstart', onTouchStart, { passive: false });
        dpad.addEventListener('touchmove', onTouchMove, { passive: false });
        dpad.addEventListener('touchend', onTouchEnd, { passive: false });
        dpad.addEventListener('touchcancel', onTouchEnd, { passive: false });

        dpad.addEventListener('mousedown', function (ev) {
            if (ev.button !== 0) return;
            swallow(ev);
            activeId = 'mouse';
            applyPoint({ dx: ev.clientX - (dpad.getBoundingClientRect().left + dpad.offsetWidth / 2),
                         dy: ev.clientY - (dpad.getBoundingClientRect().top + dpad.offsetHeight / 2),
                         r: Math.min(dpad.offsetWidth, dpad.offsetHeight) / 2 });
            wake();
        });
        window.addEventListener('mousemove', function (ev) {
            if (activeId !== 'mouse') return;
            applyPoint({ dx: ev.clientX - (dpad.getBoundingClientRect().left + dpad.offsetWidth / 2),
                         dy: ev.clientY - (dpad.getBoundingClientRect().top + dpad.offsetHeight / 2),
                         r: Math.min(dpad.offsetWidth, dpad.offsetHeight) / 2 });
        }, { passive: true });
        window.addEventListener('mouseup', function () {
            if (activeId !== 'mouse') return;
            activeId = null;
            releaseKnob();
            wake();
        }, { passive: true });

        /* ---------------- 按钮 ---------------- */
        var handlers = {
            ok:     function (on) { if (on) { PS.keyDown(13); buzz(); } else { PS.keyUp(13); } },
            menu:   function (on) { if (on) { PS.rightClick(); buzz(); } },
            cancel: function (on) { if (on) { PS.press(27, 90); buzz(); } },
            skip:   function (on) { if (on) { PS.keyDown(83); buzz(); } else { PS.keyUp(83); } },
            auto:   function (on) { if (on) { PS.press(65, 90); buzz(); } },
            log:    function (on) { if (on) { PS.press(16, 90); buzz(); } }
        };

        function buzz() {
            if (!opts.haptic) return;
            try {
                if (window.PSNative && typeof window.PSNative.haptic === 'function') {
                    window.PSNative.haptic('light');
                }
            } catch (e) { /* ignore */ }
        }

        var buttons = pad.querySelectorAll('.ps-pad-btn');
        Array.prototype.forEach.call(buttons, function (btn) {
            var act = btn.getAttribute('data-act');
            var fn = handlers[act];
            if (!fn) return;

            btn.addEventListener('touchstart', function (ev) {
                swallow(ev);
                btn.classList.add('ps-pad-held');
                fn(true);
                wake();
            }, { passive: false });

            function up(ev) {
                swallow(ev);
                btn.classList.remove('ps-pad-held');
                fn(false);
                wake();
            }
            btn.addEventListener('touchend', up, { passive: false });
            btn.addEventListener('touchcancel', up, { passive: false });

            btn.addEventListener('mousedown', function (ev) {
                if (ev.button !== 0) return;
                swallow(ev);
                btn.classList.add('ps-pad-held');
                fn(true);
                wake();
            });
            btn.addEventListener('mouseup', function (ev) {
                swallow(ev);
                btn.classList.remove('ps-pad-held');
                fn(false);
            });
        });

        /* ---------------- 自动淡出 ---------------- */
        var idleTimer = null;
        function wake() {
            pad.style.opacity = String(baseOpacity);
            clearTimeout(idleTimer);
            idleTimer = setTimeout(function () {
                if (!PS.pad.visible) return;
                pad.style.opacity = String(idleOpacity);
            }, opts.padIdleMs || 4000);
        }

        /* ---------------- 对外接口 ---------------- */
        PS.pad = {
            el: pad,
            get visible() { return !pad.classList.contains('ps-pad-off'); },
            show: function () {
                pad.classList.remove('ps-pad-off');
                pad.style.opacity = String(baseOpacity);
                wake();
            },
            hide: function () {
                pad.classList.add('ps-pad-off');
                clearDirs();
            },
            toggle: function () {
                if (this.visible) this.hide(); else this.show();
            },
            setOpacity: function (o) {
                baseOpacity = Math.max(0, Math.min(1, Number(o) || 0));
                wake();
            },
            /** 供调试/自动化调用：PS.pad.press('ok') */
            press: function (name) {
                var f = handlers[name];
                if (!f) return false;
                f(true);
                setTimeout(function () { f(false); }, 100);
                return true;
            }
        };

        /* 首次进入：等开始门消失后再亮相 */
        var gate = document.getElementById('ps-start-gate');
        if (gate) {
            var prevStarted = PS.onStarted;
            PS.onStarted = function () {
                if (prevStarted) prevStarted();
                PS.pad.show();
            };
        } else {
            PS.pad.show();
        }

        installPadLift(pad);
        log('[shim] pad ready');
    }

    /**
     * MV 的消息窗/选项窗占着屏幕下方约 1/4，手柄此时要往上抬，
     * 否则会盖住对话框文字（移动端 RPG 的常规做法）。
     */
    function installPadLift(pad) {
        var last = null;

        function boxOpen(w) {
            if (!w) return false;
            var open = (typeof w.openness === 'number') ? w.openness : (w._openness || 0);
            return w.visible !== false && open > 0;
        }

        function shouldLift() {
            try {
                var sc = (typeof SceneManager !== 'undefined') ? SceneManager._scene : null;
                if (!sc) return false;
                if (boxOpen(sc._messageWindow)) return true;
                if (boxOpen(sc._choiceWindow)) return true;
                if (boxOpen(sc._scrollTextWindow)) return true;
                if (typeof $gameMessage !== 'undefined' && $gameMessage && $gameMessage.isBusy && $gameMessage.isBusy()) return true;
            } catch (e) { /* ignore */ }
            return false;
        }

        function tick() {
            var want = shouldLift();
            if (want !== last) {
                last = want;
                pad.classList.toggle('ps-pad-lift', want);
                if (want) wakePad(pad);
            }
            setTimeout(tick, 240);
        }

        function wakePad(p) {
            p.style.opacity = String(PS.opts.padOpacity || 0.92);
        }

        tick();
    }

    /* ================================================================== *
     * 6. 诊断
     * ================================================================== */
    function showBanner(text, ms) {
        var b = document.getElementById('ps-banner');
        if (!b) {
            b = el('div', 'ps-banner');
            (document.body || document.documentElement).appendChild(b);
        }
        b.textContent = text;
        b.classList.add('ps-show');
        clearTimeout(showBanner._t);
        showBanner._t = setTimeout(function () { b.classList.remove('ps-show'); }, ms || 4200);
    }
    PS.banner = showBanner;
    PS.resumeBgmLater = resumeBgmLater;

    /**
     * 原生侧 WKWebView didFinish 时回调（GameViewController 里 evaluateJavaScript("PS.onNativeReady()")）。
     * 在这里补一次存档导入，避免 boot 阶段 XHR 还没就绪导致漏读。
     */
    PS.onNativeReady = function () {
        try { importSavesFromFiles(); } catch (e) { /* ignore */ }
        log('[shim] native ready');
        return true;
    };

    function paintLog(line) {
        var box = document.getElementById('ps-logbox');
        if (!box) {
            box = el('div', 'ps-logbox');
            (document.body || document.documentElement).appendChild(box);
        }
        box.textContent = (box.textContent + '\n' + line).slice(-3000);
    }

    function installErrorReporting() {
        window.addEventListener('error', function (e) {
            var msg = (e && e.message) || 'unknown error';
            var where = e && e.filename ? (' @ ' + e.filename.split('/').pop() + ':' + e.lineno) : '';
            showBanner('脚本错误: ' + msg + where, 8000);
            log('[error] ' + msg + where);
        }, true);
        window.addEventListener('unhandledrejection', function (e) {
            var r = e && e.reason;
            showBanner('异步错误: ' + (r && r.message || r), 6000);
            log('[reject] ' + (r && r.message || r));
        });
    }

    function installRotateHint() {
        var hint = el('div', 'ps-rotate-hint');
        hint.textContent = '请横屏游玩';
        (document.body || document.documentElement).appendChild(hint);
    }

    /* ================================================================== *
     * 7. 启动
     * ================================================================== */
    patchAudio();
    patchStorage();
    patchFont();

    function boot() {
        installTouchGuards();
        installHoverSynthesis();
        installRotateHint();
        installErrorReporting();
        installStartGate();
        installPad();
        importSavesFromFiles();
        probeStorage();
        log('[shim] ready v' + PS.version + ' ios=' + PS.isIOS + ' native=' + PS.hasNative);
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', boot);
    } else {
        boot();
    }
})();
