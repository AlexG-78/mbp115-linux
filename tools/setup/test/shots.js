// Drives MacBook Pro Setup through its pages against test/fake-kit and saves one PNG per page/state.
// Started by test/run.sh (broadway display, scratch XDG dirs); prints "FAIL ..." for every failed check.
import Adw from 'gi://Adw';
import Gdk from 'gi://Gdk?version=4.0';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gsk from 'gi://Gsk?version=4.0';
import Gtk from 'gi://Gtk?version=4.0';
import System from 'system';

import {App} from '../app.js';
import {ANSWERS, BUILD_FILE, RUN_FILE, STATE_DIR, list, readConf, readRun, writeAnswers} from '../kit.js';
import {bootGpuDialog, changesPage, removeDialog} from '../manage.js';
import {RunView} from '../run.js';

const OUT = System.programArgs[0];
const PID = new Gio.Credentials().get_unix_pid();
const app = new App(false);
Gtk.init();
Gtk.Settings.get_default().gtk_enable_animations = false;   // dialogs appear at once
let fails = 0;

const sleep = ms => new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => (r(), GLib.SOURCE_REMOVE)));
const check = (ok, what) => (print(`${ok ? 'ok  ' : 'FAIL'} ${what}`), ok || fails++);
const title = () => app.nav?.visible_page?.title;
async function until(cond, what, ms = 8000) {
    for (let t = 0; t < ms; t += 100) {
        if (cond())
            return true;
        await sleep(100);
    }
    return check(false, `timeout: ${what}`);
}

async function shot(name) {
    for (let i = 0; i < 20; i++) {   // the first frame may not be drawn yet
        const snap = new Gtk.Snapshot();
        new Gtk.WidgetPaintable({widget: app.win}).snapshot(snap, app.win.get_width(), app.win.get_height());
        const node = snap.to_node();
        if (node) {
            const r = new Gsk.CairoRenderer();
            r.realize_for_display(Gdk.Display.get_default());
            r.render_texture(node, null).save_to_png(`${OUT}/${name}.png`);
            r.unrealize();
            print(`shot ${name}`);
            return;
        }
        await sleep(100);
    }
    check(false, `nothing drawn for ${name}`);
}

const closeDialog = () => app.win.visible_dialog?.force_close();
async function dialogShot(name) {   // a dialog gets its size a few frames later
    await until(() => app.win.visible_dialog?.get_width() > 0, `dialog of ${name}`);
    await sleep(200);
    await shot(name);
    closeDialog();
}
const write = (path, fields) => GLib.file_set_contents(path, `${Object.entries(fields).map(([k, v]) => `${k}=${v}`).join('\n')}\n`);
const P1 = 'base touchpad panel keys theme login spotlight mail', P2 = 'mbpfan prochot igpu kernel';

// a run view on a status file written here (pid = this process, so it counts as alive)
async function runShot(name, fields, opts = {}, before = null) {
    write(RUN_FILE, {pid: PID, started: Math.floor(Date.now() / 1000), changed: 0, phase: 'running', step: '', done: '',
        failed: '', skipped: '', waiting: '', log: `${STATE_DIR}/setup.log`, ...fields});
    const view = new RunView(app, {since: 0, ...opts});
    before?.(view);
    view.key = null;
    view.render();
    app.show(view.page);
    app.runView = view;
    await sleep(opts.wait ?? 500);
    await shot(name);
    return view;
}

// the first widget under w (depth first) that ok() accepts
function find(w, ok) {
    for (let c = w.get_first_child(); c; c = c.get_next_sibling()) {
        const f = ok(c) ? c : find(c, ok);
        if (f)
            return f;
    }
    return null;
}
const nextButton = () => find(app.nav.visible_page, w => w.has_css_class('suggested-action'));
const rowTitled = text => find(app.nav.visible_page, w => w instanceof Adw.PreferencesRow && w.title === text);

async function reloadAs(fake) {
    GLib.setenv('FAKE', fake, true);
    app.data = await list();
}

async function main() {
    await until(() => title() === 'Welcome', 'welcome page on the first start');
    await shot('00-welcome');
    app.show(app.status('Checking the Mac …', ''));
    await sleep(200);
    await shot('00-loading');

    // the assistant on a fresh MacBookPro11,5
    app.startWizard();
    const wz = app.wizard;
    await sleep(300);
    await shot('01-this-mac');
    app.push(wz.page('system'));
    await sleep(300);
    await shot('02-system');
    check(wz.checks['dgpu-off'].sensitive && wz.on('dgpu-off'), 'dgpu-off can be chosen together with its needs');
    wz.checks.igpu.active = false;
    check(!wz.checks['dgpu-off'].sensitive, 'dgpu-off needs igpu');
    wz.checks.igpu.active = true;
    wz.checks.kernel.active = false;
    check(!wz.cleanup.sensitive, 'kernel unchecked greys "delete the build folder"');
    wz.checks.kernel.active = true;
    app.push(wz.page('controls'));
    await sleep(800);   // keys plan
    await shot('03-controls');
    wz.mode.selected = 1;
    await sleep(600);
    await shot('03-controls-gnome-mode');
    wz.mode.selected = 0;
    app.push(wz.page('appearance'));
    await sleep(300);
    await shot('04-appearance');
    app.push(wz.page('custom'));
    await sleep(300);
    await shot('04a-customize');
    check(!wz.changes.badges[1].sensitive, 'Ubuntu Dock changes greyed while Dhruva is chosen');
    wz.blur.active = false;
    check(!wz.changes['lock-sharp'][1].sensitive, 'glass changes greyed without Blur my Shell');
    wz.blur.active = true;
    wz.dock.selected = 1;
    await sleep(200);
    await shot('04a-customize-ubuntu-dock');
    check(wz.changes.badges[1].sensitive, 'Ubuntu Dock changes active with Ubuntu Dock');
    wz.dock.selected = 0;
    app.nav.pop();
    app.push(wz.page('apps'));
    await sleep(500);
    await shot('05-apps');
    app.push(wz.summary());
    await sleep(300);
    await shot('06-summary');
    wz.changes.sound[1].active = false;

    // "Set Up": answers file, ui-choices, then the fake setup.sh runs (no terminal) and the status file drives the view
    GLib.setenv('FAKE_DELAY', '0.4', true);
    app.startRun({values: wz.answers(), choices: wz.choices()});
    await until(() => readRun().step === 'theme' && app.runView, 'live run reaches the theme step');
    await sleep(300);
    await shot('07-run-live');
    await until(() => app.runView?.key?.startsWith('["reboot"'), 'live run ends in phase reboot', 20000);
    await shot('07-run-live-end');
    const conf = readConf(ANSWERS);
    check(conf.version === '1' && conf.steps.startsWith('base,touchpad,panel,keys,theme,login,spotlight,mail,mbpfan'), `setup.conf steps=${conf.steps}`);
    check(conf['keys.mode'] === 'keyd' && conf['theme.blur'] === 'yes' && conf['theme.lamp'] === 'no', 'setup.conf options');
    check(conf.offered?.split(',').includes('kernel') && !conf.offered.includes('lookfeel') && !conf.offered.includes('video'),
        `setup.conf offered=${conf.offered}`);
    const calls = new TextDecoder().decode(GLib.file_get_contents(`${GLib.get_user_config_dir()}/mbp115/ui-calls`)[1]);
    check(calls.includes('choose sound off') && calls.includes('choose dhruva on') && calls.includes('choose boot-logo on')
        && !calls.includes('choose badges'), 'ui-choices: sound off, dhruva on, boot logo on, greyed badges untouched');

    // the other first pages: a computer without a path (desktop.sh), an old Ubuntu
    await reloadAs('other');
    app.startWizard();
    await sleep(300);
    await shot('01-this-mac-other-model');
    check(!nextButton().sensitive, 'another computer: no Next, the banner points to desktop.sh');
    await reloadAs('old');
    app.startWizard();
    await sleep(300);
    await shot('01-this-mac-old-ubuntu');
    check(!nextButton().sensitive, 'MacBookPro11,5 on Ubuntu 26.04: no Next');

    // the MacBook Air 2013 (path mba6) on Ubuntu 26.04, camera set up already
    await reloadAs('air');
    app.startWizard();
    const air = app.wizard;
    await sleep(300);
    await shot('01-this-mac-air');
    check(nextButton().sensitive, 'MacBook Air on Ubuntu 26.04: Next');
    check(!rowTitled('Kernel build: 20 GB') && !find(app.nav.visible_page, w => w.subtitle === 'Kernel build: 20 GB'),
        'MacBook Air: no power and disk space rows (no kernel build)');
    app.push(air.page('system'));
    await sleep(300);
    await shot('02-system-air');
    check(air.checks.camera && air.checks.video && !['base', 'kernel', 'mbpfan', 'prochot', 'igpu', 'dgpu-off'].some(s => air.checks[s]),
        'MacBook Air: the camera and video decoding, none of the 11,5 system steps');
    check(!air.checks.camera.sensitive, 'MacBook Air: camera set up already, not chosen');
    check(air.checks.video.sensitive && air.checks.video.active,
        'MacBook Air: video decoding still to do and chosen (a step the earlier answers were not offered)');
    check(air.checks.charge?.sensitive && air.checks.charge.active && rowTitled('Charge Limit'), 'MacBook Air: the charge limit, still to do and chosen');
    check(air.checks.wake?.sensitive && air.checks.wake.active && rowTitled('Fast Wake-Up'), 'MacBook Air: the fast wake-up, still to do and chosen');
    check(!rowTitled('Graphics'), 'MacBook Air: no Graphics group');
    app.push(air.page('controls'));
    await sleep(800);
    await shot('03-controls-air');
    check(air.checks.touchpad && air.checks.desktop && !air.checks.panel, 'MacBook Air: Apple menu instead of MacBook Pro Control');
    app.push(air.page('appearance'));
    await sleep(300);
    check(air.checks.desktop.active, 'MacBook Air: mbp115 Desktop chosen (the answers of the run above, the 11,5, were not offered it)');
    check(air.changes.f3f4[1].sensitive, 'MacBook Air: F3/F4 with mbp115 Desktop');
    air.checks.desktop.active = false;
    check(!air.changes.f3f4[1].sensitive && air.changes.f3f4[0].subtitle === 'Needs Apple Menu and Menu Bar',
        `MacBook Air: F3/F4 greyed without it (${air.changes.f3f4[0].subtitle})`);
    air.checks.desktop.active = true;
    app.push(air.page('apps'));
    await sleep(300);
    await shot('05-apps-air');
    check(!air.checks.check, 'MacBook Air: no system check');
    check(air.selected().join(',') === 'video,charge,wake,touchpad,desktop,keys,theme,login,spotlight,mail', `MacBook Air selection: ${air.selected()}`);
    app.push(air.summary());
    await sleep(300);
    await shot('06-summary-air');
    await reloadAs('fresh');

    // every state of a run, from status files
    await runShot('08-run-part1-password', {step: 'base', waiting: 'sudo'});
    await runShot('08-run-part1', {step: 'theme', done: 'base touchpad panel keys'});
    app.runView.askStop();
    await dialogShot('08-run-stop-dialog');
    write(BUILD_FILE, {phase: 'build', version: '7.3.0-10', started: Math.floor(Date.now() / 1000) - 42 * 60, pid: PID, estimate: 75,
        log: `${STATE_DIR}/build.log`});
    GLib.file_set_contents(`${STATE_DIR}/build.log`, '  CC [M]  drivers/gpu/drm/amd/amdgpu/amdgpu_device.o\n  CC [M]  drivers/gpu/drm/amd/amdgpu/si.o\n  CC      kernel/sched/fair.o\n  CC [M]  drivers/platform/x86/applesmc.o\n');
    await runShot('09-run-kernel', {step: 'kernel', done: `${P1} mbpfan prochot igpu`}, {wait: 2600}, v => (v.detailsOpen = true));
    app.runView.askStop();
    await dialogShot('09-run-kernel-stop-dialog');
    await runShot('10-failed-kernel', {phase: 'failed', failed: 'kernel', done: `${P1} mbpfan prochot igpu`});
    await runShot('10-stopped', {phase: 'stopped', done: 'base touchpad panel keys theme'});
    await runShot('10-ended-unexpectedly', {pid: 999999, step: 'theme', done: 'base touchpad'});
    await runShot('11-almost-done', {phase: 'reboot', done: `${P1} ${P2}`});
    await runShot('11-almost-done-skipped', {phase: 'logout', done: 'panel', skipped: 'mail'});
    writeAnswers({steps: `${P1.replaceAll(' ', ',')},${P2.replaceAll(' ', ',')},dgpu-off,check`});
    await reloadAs('installed');
    await runShot('12-after-restart', {step: 'dgpu-off', waiting: 'sudo', done: ''}, {resume: true});
    await reloadAs('fresh');
    await runShot('12-after-restart-problems', {step: 'dgpu-off', done: ''}, {resume: true});
    await runShot('13-ready', {phase: 'done', done: `${P1} ${P2} dgpu-off check`});

    // a set-up Mac: manage, single changes, dialogs
    GLib.setenv('FAKE', 'installed', true);
    app.reload();
    await until(() => title() === 'MacBook Pro Setup' && app.data.get('base').state === 'update', 'manage page');
    await sleep(300);
    await shot('14-manage');
    app.push(changesPage(app));
    await sleep(500);
    await shot('15-single-changes');
    const own = w => {   // the row with the user's own parameters (banners in the fake list)
        for (let c = w.get_first_child(); c; c = c.get_next_sibling()) {
            const f = c.reset?.visible ? c : own(c);
            if (f)
                return f;
        }
        return null;
    };
    const mine = own(app.nav.visible_page);
    check(mine?.active, 'parameters changed by the user: the switch stays on, Reset is offered');
    mine.reset.emit('clicked');
    await until(() => app.win.visible_dialog, 'reset dialog');
    check(app.win.visible_dialog.body.includes('{"position":"left"') && app.win.visible_dialog.body.includes('→'), 'reset dialog lists the values');
    await dialogShot('15-reset-dialog');
    mine.reset.emit('clicked');
    await until(() => app.win.visible_dialog, 'reset dialog again');
    app.win.visible_dialog.emit('response', 'reset');
    closeDialog();
    const uiCalls = () => new TextDecoder().decode(GLib.file_get_contents(`${GLib.get_user_config_dir()}/mbp115/ui-calls`)[1]);
    await until(() => uiCalls().includes('reset banners'), 'reset only after the dialog');
    app.nav.pop();
    removeDialog(app, 'mail');
    await dialogShot('16-remove-mail');
    removeDialog(app, 'keys');
    await dialogShot('16-remove-keys');
    bootGpuDialog(app, 'dgpu');
    await dialogShot('16-start-on-radeon');

    // a MacBook Air with the camera set up: its own groups, no system check
    GLib.setenv('FAKE', 'air', true);
    app.reload();
    await until(() => title() === 'MacBook Pro Setup' && app.data?.get('camera'), 'manage page of the MacBook Air');
    await sleep(300);
    await shot('14-manage-air');
    check(rowTitled('FaceTime Camera') && rowTitled('Video Decoding') && rowTitled('Charge Limit') && rowTitled('Fast Wake-Up') &&
        !rowTitled('System Check'), 'MacBook Air manage page: camera, video decoding, charge limit and fast wake-up, no system check');
    GLib.setenv('FAKE', 'installed', true);

    Adw.StyleManager.get_default().color_scheme = Adw.ColorScheme.FORCE_DARK;
    app.reload();
    await until(() => title() === 'MacBook Pro Setup' && app.data, 'manage page (dark)');
    await sleep(500);
    await shot('dark-14-manage');
    await runShot('dark-09-run-kernel', {step: 'kernel', done: `${P1} mbpfan prochot igpu`}, {wait: 800});
    await runShot('dark-11-almost-done', {phase: 'reboot', done: `${P1} ${P2}`});
    app.show(app.status('x', 'y'));
}

GLib.idle_add(GLib.PRIORITY_DEFAULT, () => {
    main().catch(e => {
        fails++;
        print(`FAIL exception: ${e}\n${e.stack}`);
    }).finally(() => app.quit());
    return GLib.SOURCE_REMOVE;
});
await app.runAsync([System.programInvocationName]);
print(fails ? `${fails} failed` : 'all ok');
System.exit(fails ? 1 : 0);
