// A setup run: progress of part 1 (with you), part 2 (kernel build, without you) and part 3 (after the restart),
// then stopped/failed, almost done or done. Progress comes only from setup.sh's status file, never from its output.
import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk?version=4.0';

import {LOG, RUN_FILE, SETUP, STATE_DIR, _, answersSteps, fmt, lastReport, minutes, openInTerminal, readBuild,
    readRun, run, title} from './kit.js';
import {bootGpuDialog} from './manage.js';
import {button, group, header, label, navPage, note, pills, row, stateRow} from './widgets.js';

let Vte = null;
try {
    Vte = (await import('gi://Vte?version=3.91')).default;   // gir1.2-vte-3.91, brought by the base step
} catch {}

const END = ['stopped', 'failed', 'done', 'reboot', 'logout'];
const home = p => (p ?? '').replace(GLib.get_home_dir(), '~');

export class RunView {
    // since: start time of the run this view launched (older status files are ignored); 0 = watch a running one
    constructor(app, {resume = false, only = null, again = [], ask = false, since = 0} = {}) {
        this.app = app;
        this.resume = resume;
        this.only = only;
        this.again = again;
        this.ask = ask;
        this.since = since;
        const chosen = new Set(only ?? (answersSteps().length ? answersSteps() : app.data.steps.map(s => s.step)));   // no answers: a command-line run
        this.steps = app.data.steps.map(s => s.step).filter(s => chosen.has(s) && s !== 'lookfeel');
        this.banner = new Adw.Banner();
        this.stopButton = button(_('Stop …'), () => this.askStop());
        this.box = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, vexpand: true});
        let content = this.box;
        if (Vte) {
            this.term = new Vte.Terminal({vexpand: true, scrollback_lines: 10000});
            this.term.connect('child-exited', () => ((this.child = 0), (this.exited = true), this.render()));
            content = new Gtk.Paned({orientation: Gtk.Orientation.VERTICAL, start_child: this.box, end_child: this.term,
                shrink_start_child: false, position: 330});
        }
        this.page = navPage({title: _('Setup'), content, end: [this.stopButton], banner: this.banner});
        GLib.mkdir_with_parents(STATE_DIR, 0o755);
        this.monitor = Gio.File.new_for_path(RUN_FILE).monitor_file(Gio.FileMonitorFlags.NONE, null);
        this.monitor.connect('changed', () => this.render());
        this.timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 2, () => (this.render(), GLib.SOURCE_CONTINUE));
        this.opened = GLib.get_monotonic_time();
        this.render();
    }

    dispose() {
        this.monitor.cancel();
        if (this.timer)
            GLib.Source.remove(this.timer);
        this.timer = 0;
    }

    part(step) {
        return this.app.data.get(step)?.part ?? 1;
    }

    launch(argv) {
        if (this.term) {
            this.term.spawn_async(Vte.PtyFlags.DEFAULT, GLib.get_home_dir(), argv, null, GLib.SpawnFlags.DEFAULT, null, -1, null,
                (_t, pid, error) => {
                    this.child = pid;
                    this.launchError = error?.message;
                    this.render();
                });
        } else if (!openInTerminal(argv)) {
            this.launchError = _('No terminal app found (Ptyxis, GNOME Terminal, Console or xterm).');
        }
        this.render();
    }

    // closing the window ends an embedded terminal and with it the run: ask first
    closeRequest() {
        if (!this.child)
            return false;
        const d = new Adw.AlertDialog({heading: _('Setup Is Still Running'),
            body: _('Closing the window stops the current step at once.')});
        d.add_response('cancel', _('Cancel'));
        d.add_response('close', _('Close Anyway'));
        d.set_response_appearance('close', Adw.ResponseAppearance.DESTRUCTIVE);
        d.default_response = d.close_response = 'cancel';
        d.connect('response', (_d, r) => r === 'close' && ((this.child = 0), this.app.win.close()));
        d.present(this.app.win);
        return true;
    }

    askStop() {
        const s = readRun();
        const kernel = s.step === 'kernel';
        const d = new Adw.AlertDialog({
            heading: kernel ? _('Stop After the Kernel Build?') : _('Stop Setup?'),
            body: `${kernel || !s.step ? '' : `${fmt(_('“%s” finishes first.'), title(s.step))}\n\n`}${_('To quit at once: ⌃C in the terminal.')}`,
        });
        d.add_response('stop', kernel ? _('Stop After the Build') : _('Stop After This Step'));
        d.add_response('continue', _('Continue Setup'));
        d.set_response_appearance('continue', Adw.ResponseAppearance.SUGGESTED);
        d.default_response = d.close_response = 'continue';
        d.connect('response', async (_d, r) => {
            if (r !== 'stop')
                return;
            const res = await run([SETUP, '--stop']);
            this.stopping = res.ok;
            this.app.toast(res.ok ? _('Setup stops after this step.') : res.out || _('That did not work.'));
            this.render();
        });
        d.present(this.app.win);
    }

    render() {
        const s = readRun();
        const fresh = s.pid && s.started >= this.since - 5;
        const view = !fresh ? this.launchError || this.exited ? 'nostart' : 'starting'
            : END.includes(s.phase) ? s.phase === 'failed' || s.phase === 'stopped' ? 'stopped' : s.phase
                : !s.alive ? 'died' : s.step === 'kernel' ? 'kernel' : 'part';
        const key = JSON.stringify([view, s.phase, s.step, s.done, s.failed, s.skipped, s.waiting, this.stopping, this.launchError]);
        this.banners(view, s);
        if (key === this.key) {
            this.tick?.();
            return;
        }
        this.key = key;
        this.tick = this.logTail = null;
        if (['stopped', 'died', 'nostart', 'reboot', 'logout', 'done'].includes(view))
            this.app.notify(view === 'done' ? _('Setup is done') : ['reboot', 'logout'].includes(view) ? _('Setup is almost done')
                : _('Setup stopped'), '');
        else if (s.waiting)
            this.app.notify(_('MacBook Pro Setup is waiting for you'), s.waiting === 'sudo' ? _('The terminal asks for your password.') : '');
        if (s.waiting)
            this.term?.grab_focus();

        const page = new Adw.PreferencesPage({vexpand: true});
        const running = ['starting', 'part', 'kernel'].includes(view);
        this.stopButton.visible = running && view !== 'starting';
        this.stopButton.sensitive = !this.stopping;
        this.stopButton.label = this.stopping ? _('Stopping …') : _('Stop …');
        if (running)
            this.progress(page, view, s);
        else if (view === 'reboot' || view === 'logout')
            this.almostDone(page, s);
        else if (view === 'done')
            this.ready(page, s);
        else
            this.stopped(page, view, s);
        if (this.term)
            this.term.visible = running || ['stopped', 'died', 'nostart'].includes(view);
        for (let c; (c = this.box.get_first_child());)
            this.box.remove(c);
        this.box.append(page);
    }

    banners(view, s) {
        const late = view === 'starting' && !this.launchError && GLib.get_monotonic_time() - this.opened > 60e6;
        this.banner.title = late ? _('No status yet. See the terminal window.')
            : s.waiting === 'sudo' ? _('The terminal is waiting for your password.') : _('The terminal is waiting for you.');
        this.banner.revealed = late || (['part', 'kernel'].includes(view) && !!s.waiting);
    }

    stepRow(step, s) {
        const kind = s.failed.includes(step) ? 'failed' : s.done.includes(step) ? 'done'
            : s.step === step && s.alive ? 'running' : 'todo';
        const r = stateRow(kind, title(step));
        if (s.skipped.includes(step))
            r.add_suffix(label(_('Skipped'), 'dim-label'));
        if (kind === 'running' && s.waiting)
            r.add_suffix(label(_('Waiting for You'), 'accent'));
        if (kind === 'failed')
            r.add_suffix(button(_('Open Log'), () => this.app.openFile(s.log || LOG)));
        return r;
    }

    progress(page, view, s) {
        const current = s.step ? this.part(s.step) : this.resume ? 3 : this.part(this.steps.find(x => !s.done.includes(x) && !s.skipped.includes(x)));
        const rows = this.steps.filter(x => this.part(x) === current);
        const parts = new Set(this.steps.map(x => this.part(x)).filter(p => p < 3)).size;
        const wt = this.page.windowTitle;
        wt.title = this.resume ? _('Welcome Back') : this.only ? _('Setup') : fmt(_('Part %d of %d'), current, parts);
        wt.subtitle = view === 'starting' ? _('Starting …') : this.resume ? _('After the Restart')
            : !s.step ? s.done.length ? '' : _('Starting …')
                : fmt(_('%s · Step %d of %d'), title(s.step), rows.indexOf(s.step) + 1, rows.length);
        if (this.resume)
            this.verify(page);
        if (view === 'kernel')
            this.kernel(page);
        const g = group(page);
        rows.forEach(x => g.add(this.stepRow(x, s)));
        if (view === 'kernel') {
            group(page).add(row(_('Sleep Is Blocked'), _('Until the build is done.'), 'weather-clear-night-symbolic'));
            this.details(page);
            return;
        }
        const more = group(page);
        if (!this.term && current < 3)
            more.add(row(_('Password in the Terminal Window'), '', 'utilities-terminal-symbolic'));
        const later = this.steps.filter(x => this.part(x) === 2);
        if (current === 1 && later.length)
            more.add(row(fmt(_('Then: Part 2 Without You, %s'), minutes(later.reduce((a, x) => a + this.app.data.get(x).minutes, 0))),
                later.map(title).join(', '), 'dialog-information-symbolic'));
    }

    // after the restart: did what needed the restart arrive? (macOS can set the startup graphics back to the Radeon)
    verify(page) {
        const g = group(page);
        for (const x of this.steps.filter(y => this.part(y) < 3 && this.app.data.get(y).after === 'reboot')) {
            const st = this.app.data.get(x);
            const ok = ['done', 'update', 'pending-logout'].includes(st.state);
            const r = stateRow(ok ? 'done' : 'failed', x === 'kernel' && ok
                ? fmt(_('Kernel %s Is Running'), new TextDecoder().decode(GLib.file_get_contents('/proc/sys/kernel/osrelease')[1]).trim())
                : title(x), ok ? '' : st.detail);
            if (!ok && x === 'igpu')
                r.add_suffix(button(_('Start on Intel …'), () => bootGpuDialog(this.app, 'igpu')));
            g.add(r);
        }
    }

    // part 2: the kernel build, with mbp115-kernel's own progress (elapsed, estimate from the last build)
    kernel(page) {
        const g = group(page);
        g.add(header({icon: 'system-run-symbolic', title: _('Building the Kernel'),
            description: _('Notification when done')}));
        const box = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 6});
        const line = new Gtk.Box();
        const elapsed = label('', 'dim-label'), left = label('', 'dim-label');
        left.hexpand = true;
        left.halign = Gtk.Align.END;
        line.append(elapsed);
        line.append(left);
        const bar = new Gtk.ProgressBar();
        const spinner = new Adw.Spinner({halign: Gtk.Align.CENTER});
        [line, bar, spinner].forEach(w => box.append(w));
        g.add(box);
        this.tick = () => {
            const b = readBuild();
            const est = Number(b.estimate) || 0, start = Number(b.started) || 0;
            const known = est > 0 && start > 0;
            [line.visible, bar.visible, spinner.visible] = [known, known, !known];
            if (!known)
                return;
            const done = (Date.now() / 1000 - start) / 60;
            elapsed.label = fmt(_('Building for %d min.'), Math.floor(done));
            left.label = est > done ? fmt(_('%s left'), minutes(est - done)) : _('Almost done');
            bar.fraction = Math.min(Number(b.progress) > 0 ? b.progress / 100 : done / est, 0.99);
            this.logTail?.(b.log);
        };
        this.tick();
    }

    details(page) {
        const exp = new Adw.ExpanderRow({title: _('Details'), subtitle: _('Last lines of the build log'), expanded: !!this.detailsOpen});
        exp.connect('notify::expanded', () => (this.detailsOpen = exp.expanded));
        const text = new Gtk.Label({xalign: 0, wrap: true, selectable: true, css_classes: ['monospace', 'caption'],
            margin_top: 8, margin_bottom: 8, margin_start: 12, margin_end: 12});
        exp.add_row(text);
        group(page).add(exp);
        this.logTail = async log => {
            if (!log || !this.detailsOpen)
                return;
            exp.subtitle = fmt(_('Last lines of %s'), home(log));
            text.label = (await run(['tail', '-n', '4', log])).out;
        };
        this.tick?.();
    }

    stopped(page, view, s) {
        const failed = view === 'nostart' ? undefined : s.failed[0];   // the status file is from an earlier run
        this.page.windowTitle.title = _('Setup Stopped');
        this.page.windowTitle.subtitle = failed ? title(failed) : '';
        const g = group(page);
        g.add(header({icon: failed || view !== 'stopped' ? 'dialog-error-symbolic' : 'media-playback-pause-symbolic',
            iconClass: failed || view !== 'stopped' ? 'error' : 'dim-label',
            title: failed ? fmt(_('“%s” Failed'), title(failed)) : {died: _('Setup Ended Unexpectedly'), nostart: _('Setup Did Not Start')}[view] ?? _('Setup Stopped'),
            description: failed === 'kernel' ? _('Light sleep only, until the kernel is installed.')
                : failed ? _('See the log.')
                    : {died: _('Terminal closed or setup crashed.'), nostart: this.launchError ?? _('No status yet. See the terminal window.')}[view]
                        ?? ''}));
        const list = group(page);
        for (const p of [1, 2, 3]) {
            const done = this.steps.filter(x => this.part(x) === p && s.done.includes(x));
            if (done.length)
                list.add(stateRow('done', fmt(_('Part %d · Done: %d'), p, done.length), done.map(title).join(', ')));
        }
        this.steps.filter(x => !s.done.includes(x)).forEach(x => list.add(this.stepRow(x, s)));
        const restart = this.steps.filter(x => s.done.includes(x) && this.app.data.get(x).after === 'reboot');
        list.add(pills(button(_('Later'), () => this.app.reload()),
            button(_('Try Again'), () => this.app.startRun({only: this.only, again: this.again, ask: this.ask, resume: this.resume}), 'suggested-action')));
        if (restart.length)
            list.add(note(fmt(_('A restart is still needed, for %s.'), restart.map(title).join(', '))));
    }

    almostDone(page, s) {
        const logout = s.phase === 'logout';
        const after = this.steps.filter(x => this.part(x) === 3 && !s.done.includes(x));
        this.page.windowTitle.title = _('Almost Done');
        this.page.windowTitle.subtitle = '';
        const g = group(page);
        const two = this.steps.some(x => this.part(x) === 2);
        const done = s.done.length ? fmt(_('Steps done: %d.'), s.done.length) : '';   // a run can find nothing left to do
        const more = !after.length ? '' : fmt(logout ? _('After you log in again: %d more.') : _('After the restart: %d more.'), after.length);
        g.add(header({icon: 'object-select-symbolic', iconClass: 'success', title: this.only ? _('Almost Done') : two ? _('Parts 1 and 2 Are Done') : _('Part 1 Is Done'),
            description: `${done} ${more}`.trim()}));
        if (logout) {
            group(page).add(row(_('Log Out of the Desktop Once'), _('Desktop session, not an online account. Open apps close.'),
                'system-log-out-symbolic'));
        }
        if (after.length) {
            const a = group(page, logout ? _('After Logging In Again') : _('After the Restart'));
            after.forEach(x => a.add(stateRow('todo', title(x))));
        }
        if (s.done.includes('igpu'))
            group(page).add(row(title('igpu'), _('Takes effect after a restart. If the screen stays black: in GRUB press e, add mbp115.gpu=dgpu to the linux line, press F10.'), 'video-display-symbolic'));
        this.hints(page, s);
        const end = group(page);
        end.add(pills(button(logout ? _('Log Out Later') : _('Restart Later'), () => this.app.toast(_('The app opens again after the next login.'))),
            button(logout ? _('Log Out of Desktop Now') : _('Restart Now'), () => run(['gnome-session-quit', logout ? '--logout' : '--reboot']), 'suggested-action')));
    }

    hints(page, s) {
        if (s.skipped.length)
            group(page).add(stateRow('todo', _('Skipped'), s.skipped.map(title).join(', ')));
        if (s.done.includes('mail'))
            group(page, _('Still to Do')).add(row(_('Turn On the Add-on in Thunderbird'), _('Add-ons and Themes › Extensions › “Mail Quick Actions”'), 'mail-unread-symbolic'));
    }

    ready(page, s) {
        this.page.windowTitle.title = _('Set Up');
        this.page.windowTitle.subtitle = '';
        group(page).add(header({icon: 'object-select-symbolic', iconClass: 'success', title: _('Setup Complete'),
            description: s.done.length ? fmt(_('Steps done: %d.'), s.done.length) : this.resume || s.skipped.length ? '' : _('Nothing to do.')}));
        this.hints(page, s);
        const report = lastReport();
        if (report) {   // its last lines: "All checks passed (0 warnings)." or "2 check(s) failed, …"
            const sum = new TextDecoder().decode(GLib.file_get_contents(report)[1]).match(/^(All checks passed.*|\d+ check\(s\) failed.*)$/m);
            const r = row(sum?.[1] ?? _('System Check'), fmt(_('Report in %s'), home(report)), 'security-high-symbolic');
            r.add_suffix(button(_('Show Report'), () => this.app.openFile(report)));
            group(page, _('System Check')).add(r);
        }
        const more = group(page);
        const settings = new Adw.ButtonRow({title: _('Open Settings'), end_icon_name: 'adw-external-link-symbolic'});
        settings.connect('activated', () => this.app.openSettings());
        more.add(settings);
        more.add(pills(button(_('_Done'), () => this.app.reload(), 'suggested-action')));
    }
}
