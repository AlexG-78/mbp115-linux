// Stand-in for an app that brings back its own two windows. Started by the Reopen check in run.sh.
imports.gi.versions.Gtk = '4.0';
const {Gtk} = imports.gi;

const app = new Gtk.Application({application_id: 'org.mbp115.TestWindow'});
app.connect('activate', () => {
    for (const title of ['one', 'two'])
        new Gtk.ApplicationWindow({application: app, title, default_width: 300, default_height: 200}).present();
});
app.run([]);
