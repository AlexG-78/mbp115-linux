// Hardware discovery and sensor reads (all plain sysfs files, readable without root).
import {gettext as _} from 'resource:///org/gnome/shell/extensions/extension.js';

import {N_, exists, listDir, readNumber, readSync, readText} from './util.js';

export const SMC = '/sys/devices/platform/applesmc.768';
export const LIGHT = `${SMC}/light`;

// SMC temperature keys of the MacBookPro11,x (unknown keys are shown as the raw key)
const SMC_NAMES = {
    TA0P: N_('Ambient'), TA0V: N_('Ambient'),
    TB0T: N_('Battery'), TB1T: N_('Battery cell 1'), TB2T: N_('Battery cell 2'),
    TC0E: N_('CPU die'), TC0F: N_('CPU die'), TC0P: N_('CPU proximity'),
    TC1C: N_('CPU core 1'), TC2C: N_('CPU core 2'), TC3C: N_('CPU core 3'), TC4C: N_('CPU core 4'),
    TCGC: N_('Intel GPU'), TCSA: N_('CPU system agent'), TCXC: N_('CPU (PECI)'),
    TG0D: N_('Radeon die'), TG0P: N_('Radeon proximity'), TG1D: N_('Radeon die'),
    TM0P: N_('Memory'), TM0S: N_('Memory'), TPCD: N_('Chipset'), TP0P: N_('Chipset'),
    Ts0P: N_('Palm rest'), Ts1P: N_('Palm rest'), Ts0S: N_('Case bottom'),
    TW0P: N_('Wi-Fi'), TI0P: N_('Thunderbolt'), TI1P: N_('Thunderbolt'),
};
const SMC_PREFIX = [
    ['TC', N_('CPU')], ['TG', N_('Radeon')], ['TH', N_('SSD')], ['TB', N_('Battery')], ['Ts', N_('Case')],
    ['TM', N_('Memory')], ['TW', N_('Wi-Fi')], ['TP', N_('Chipset')], ['TA', N_('Ambient')], ['TI', N_('Thunderbolt')],
];

export function smcName(key) {
    const name = SMC_NAMES[key] ?? SMC_PREFIX.find(([p]) => key.startsWith(p))?.[1];
    return name ? _(name) : key;
}

export function discover() {
    const hw = {dgpu: null, igpu: null, coretemp: null, smc: null, bat: null, ac: null, cpus: [], light: null};
    for (const d of listDir('/sys/bus/pci/devices')) {
        const base = `/sys/bus/pci/devices/${d}`;
        if (!(readSync(`${base}/class`) ?? '').startsWith('0x03'))
            continue;
        const vendor = readSync(`${base}/vendor`);
        if (vendor === '0x1002')
            hw.dgpu = base;
        else if (vendor === '0x8086')
            hw.igpu = base;
    }
    for (const h of listDir('/sys/class/hwmon')) {
        const base = `/sys/class/hwmon/${h}`;
        const name = readSync(`${base}/name`);
        if (name === 'coretemp' && !hw.coretemp)
            hw.coretemp = base;
        else if (name === 'applesmc')
            hw.smc = base;
    }
    // applesmc before Linux 7.3 kept fans and temperatures in the platform directory
    if (!(hw.smc && exists(`${hw.smc}/fan1_input`)) && exists(`${SMC}/fan1_input`))
        hw.smc = SMC;
    for (const b of listDir('/sys/class/power_supply')) {
        const type = readSync(`/sys/class/power_supply/${b}/type`);
        if (type === 'Battery' && !hw.bat)
            hw.bat = `/sys/class/power_supply/${b}`;
        else if (type === 'Mains' && !hw.ac)
            hw.ac = `/sys/class/power_supply/${b}`;
    }
    hw.cpus = listDir('/sys/devices/system/cpu').filter(n => /^cpu\d+$/.test(n))
        .map(n => `/sys/devices/system/cpu/${n}/cpufreq/scaling_cur_freq`);
    if (exists(LIGHT))
        hw.light = LIGHT;
    return hw;
}

// raw ambient light (0-255, the brighter of the two sensors) or null
export async function readLight(hw) {
    if (!hw.light)
        return null;
    const m = (await readText(hw.light) ?? '').match(/\(\s*(\d+)\s*,\s*(\d+)\s*\)/);
    return m ? Math.max(Number(m[1]), Number(m[2])) : null;
}

export async function readBattery(hw) {
    if (!hw.bat)
        return null;
    const b = hw.bat;
    const [status, pnow, cnow, vnow, full, design, efull, edesign, cycles, temp, acOnline] = await Promise.all([
        readText(`${b}/status`), readNumber(`${b}/power_now`), readNumber(`${b}/current_now`), readNumber(`${b}/voltage_now`),
        readNumber(`${b}/charge_full`), readNumber(`${b}/charge_full_design`),
        readNumber(`${b}/energy_full`), readNumber(`${b}/energy_full_design`),
        readNumber(`${b}/cycle_count`), readNumber(`${b}/temp`), hw.ac ? readNumber(`${hw.ac}/online`) : null]);
    const watts = pnow !== null ? pnow / 1e6 : cnow !== null && vnow !== null ? cnow * vnow / 1e12 : null;
    const f = full ?? efull, d = design ?? edesign;
    return {
        status, watts, cycles,
        health: f && d ? Math.round(f / d * 100) : null,
        temp: temp !== null ? temp / 10 : null,
        onBattery: acOnline !== null ? acOnline === 0 : status === 'Discharging',
    };
}

// hottest SMC temperatures [{key, name, c}], not-fitted sensors (-127 °C) skipped
export async function readSmcTemps(hw, count = 6) {
    if (!hw.smc)
        return [];
    const files = listDir(hw.smc).filter(n => /^temp\d+_input$/.test(n));
    const rows = await Promise.all(files.map(async f => {
        const [v, label] = await Promise.all([readNumber(`${hw.smc}/${f}`), readText(`${hw.smc}/${f.replace('_input', '_label')}`)]);
        return v === null || v / 1000 <= -100 || v === 0 ? null : {key: label ?? f, c: v / 1000};
    }));
    const seen = new Set();
    return rows.filter(Boolean).sort((a, b) => b.c - a.c)
        .filter(r => {
            const name = smcName(r.key);
            if (seen.has(name))
                return false;
            seen.add(name);
            r.name = name;
            return true;
        }).slice(0, count);
}

export async function readFans(hw) {
    if (!hw.smc)
        return [];
    const fans = [];
    for (let i = 1; i <= 2; i++) {
        const [now, min, max] = await Promise.all([readNumber(`${hw.smc}/fan${i}_input`),
            readNumber(`${hw.smc}/fan${i}_min`), readNumber(`${hw.smc}/fan${i}_max`)]);
        if (now !== null)
            fans.push({now, min, max});
    }
    return fans;
}

// Radeon temperature and shader clock - only call while the Radeon is powered (D0)
export async function readRadeon(hw) {
    const hwmon = listDir(`${hw.dgpu}/hwmon`).find(h => h.startsWith('hwmon'));
    const temp = hwmon ? await readNumber(`${hw.dgpu}/hwmon/${hwmon}/temp1_input`) : null;
    let mhz = null;
    const levels = await readText(`${hw.dgpu}/pp_dpm_sclk`);
    const m = (levels ?? '').match(/(\d+)\s*Mhz\s*\*/i);
    if (m)
        mhz = Number(m[1]);
    else if (hwmon)
        mhz = (await readNumber(`${hw.dgpu}/hwmon/${hwmon}/freq1_input`)) / 1e6 || null;
    return {temp: temp !== null ? Math.round(temp / 1000) : null, mhz: mhz ? Math.round(mhz) : null};
}

