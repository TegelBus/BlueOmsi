// BlueOmsi's start screen: a shift, not a bus duty. Pick the area (a map and a district of
// it), the unit (which calls dispatch sends), the vehicle and when the shift is, and start.
// The choice goes to the police mod as its settings (unit, callsign, on duty at once).

import { html, useState, useEffect } from '../../vendor/preact-htm.js';
import { useStore, S, toast } from '../store.js';
import { t } from '../i18n.js';
import { Icon } from '../icons.js';
import { Picture, Spinner } from '../ui.js';
import { choose, curMap, start, saveSettings } from '../data.js';
import { call } from '../api.js';
import { MapPicker } from './map-picker.js';
import { mapPicture, entryName } from './drive.js';
import { remembered, remember } from '../store.js';

const UNITS = [
  {
    id: 'Emergency Response', icon: 'alert', title: 'Emergency Response',
    text: 'First on scene for everything: collisions, disturbances, pursuits, stolen vehicles.',
    calls: ['All 19 kinds of call', 'Pursuits', 'Burglaries', 'Fights', 'Hit and run'],
  },
  {
    id: 'Traffic Police', icon: 'speed', title: 'Traffic Police',
    text: 'The road is yours: speed checks, DUI checkpoints, breakdowns and every collision.',
    calls: ['Speed checks', 'DUI checkpoints', 'Collisions', 'Hit and run', 'Stolen vehicles', 'Road rage', 'Abandoned vehicles', 'Animals on the road'],
  },
  {
    id: 'Community Policing', icon: 'user', title: 'Community Policing',
    text: 'Know the neighbourhood: disturbances, suspicious people, shoplifters, traffic checks.',
    calls: ['Disturbances', 'Fights', 'Burglaries', 'Drunk people', 'Shoplifting', 'Missing persons', 'Traffic checks'],
  },
];

const SHIFTS = [
  { id: 'day', title: 'Day shift', time: 7 * 60, hours: '07:00 - 15:00', icon: 'sun' },
  { id: 'evening', title: 'Evening shift', time: 15 * 60, hours: '15:00 - 23:00', icon: 'sunset' },
  { id: 'night', title: 'Night shift', time: 23 * 60, hours: '23:00 - 07:00', icon: 'moon' },
];

// what the radio says while you choose (made up, of course)
const RADIO = [
  ['17-04', 'on scene, minor collision, no injuries'],
  ['DISPATCH', 'any unit near the station, shoplifter held by store detective'],
  ['17-12', 'traffic stop completed, driver warned'],
  ['DISPATCH', 'ANPR hit, stolen hatchback heading out of town'],
  ['17-09', 'available again'],
  ['DISPATCH', 'noise complaint, upstairs flat, second call'],
  ['17-02', 'speed check finished, three tickets'],
  ['DISPATCH', 'broken-down van blocking the right lane'],
];

const TRAFFIC = [['quiet', 'Quiet', 40], ['normal', 'Normal', 100], ['busy', 'Rush hour', 180]];

const POLICE = /poli[zc]ei|police|politie|polis|polic[íi]a|gendarm|carabin|streif|funk|emergency|\bpol\b|swat/i;

function isPolice(v) {
  return POLICE.test(`${v.name} ${v.file} ${v.folder || ''} ${v.type_name || ''} ${(v.paints || []).join(' ')}`);
}

/** The police mod's settings: what the shift tells it. */
async function tellPoliceMod(values) {
  const st = await call('plugins_status').catch(() => null);
  const mod = (st?.plugins || []).find((p) => /^police/i.test(p.name || ''));
  if (!mod) return false;
  if (mod.enabled === false || mod.state === 'off') await call('plugin_set_enabled', { name: mod.name, on: true }).catch(() => {});
  await call('plugin_settings_save', { name: mod.name, values: { ...(mod.values || {}), ...values } }).catch(() => {});
  return true;
}

function Step({ n, title, hint, children, class: cls = '' }) {
  return html`<section class=${'bo-step ' + cls} data-code=${`SEC-0${n} / ${title.toUpperCase()}`}>
    <header><span class="bo-num">${n}</span><div><h2>${t(title)}</h2>${hint && html`<p>${t(hint)}</p>`}</div></header>
    ${children}
  </section>`;
}

export function ShiftPage() {
  const s = useStore();
  const c = s.choice;
  const m = curMap();
  const [picking, setPicking] = useState(false);
  const [unit, setUnit] = useState(() => remembered('bo_unit', 'Emergency Response'));
  const [shift, setShift] = useState(() => remembered('bo_shift', 'day'));
  const [traffic, setTraffic] = useState(() => remembered('bo_traffic', 'normal'));
  const [callsign, setCallsign] = useState(() => remembered('bo_callsign', '17-01'));
  const [allVehicles, setAll] = useState(false);
  const [query, setQuery] = useState('');
  const [starting, setStarting] = useState(false);

  useEffect(() => remember('bo_unit', unit), [unit]);
  useEffect(() => remember('bo_shift', shift), [shift]);
  useEffect(() => remember('bo_traffic', traffic), [traffic]);
  useEffect(() => remember('bo_callsign', callsign), [callsign]);

  const vehicles = s.vehicles || [];
  const police = vehicles.filter(isPolice);
  const shown = (allVehicles || !police.length ? vehicles : police)
    .filter((v) => !query || `${v.name} ${v.manufacturer || ''}`.toLowerCase().includes(query.toLowerCase()))
    .slice(0, 60);
  const veh = vehicles.find((v) => v.file === c.bus);
  const districts = m?.entry_points || [];
  const u = UNITS.find((x) => x.id === unit) || UNITS[0];
  const sh = SHIFTS.find((x) => x.id === shift) || SHIFTS[0];

  const go = async () => {
    if (!m) return toast(t('Choose an area first.'), 'error');
    if (!c.bus) return toast(t('Choose a vehicle first.'), 'error');
    setStarting(true);
    try {
      // plugins on, walking allowed: the police mod needs both
      await saveSettings({ disable_plugins: false, get_up: true });
      await tellPoliceMod({ unit, callsign: callsign || '17-01', auto_duty: true });
      const tr = TRAFFIC.find((x) => x[0] === traffic) || TRAFFIC[1];
      choose({ free: true, line: null, tour: null, start_trip: null, time: sh.time, traffic: tr[2], lan_mode: 'off' });
      await start();
    } finally {
      setStarting(false);
    }
  };

  return html`<div class="bo-shift">
    <div class="bo-hero">
      <div class="bo-lightbar"><i class="l"></i><i class="r"></i></div>
      <div class="bo-hero-text">
        <span class="bo-kicker">${t('BlueOmsi Dispatch')}</span>
        <h1>${t('Ready for your shift?')}</h1>
        <p>${t('Pick your area and unit, grab a car, and dispatch will take it from there.')}</p>
      </div>
      <div class="bo-ticker"><div>${RADIO.map(([who, what]) => html`<b>${who}</b>${t(what)}`)}</div></div>
      <label class="bo-callsign">
        <span>${t('Callsign')}</span>
        <input value=${callsign} maxlength="12" onInput=${(e) => setCallsign(e.target.value.toUpperCase())} />
      </label>
    </div>

    <div class="bo-grid">
      <${Step} n="1" title="Area" hint="The city you patrol and the district you start in." class="bo-area">
        ${!s.maps ? html`<div class="bo-muted"><${Spinner} /> ${t('Reading the maps…')}</div>`
          : !m ? html`<button class="bo-big" onClick=${() => setPicking(true)}>${t('Choose an area')}</button>`
          : html`
            <button type="button" class="bo-map" onClick=${() => setPicking(true)} title=${t('Change area')}>
              <${Picture} src=${mapPicture(m.file)} />
              <span class="bo-map-label"><b>${m.friendly || m.name}</b><small>${t('{n} districts', { n: districts.length })} · ${t('change')}</small></span>
            </button>
            <div class="bo-chips">
              <button class=${'bo-chip' + (c.entry === -1 || c.entry == null ? ' on' : '')} onClick=${() => choose({ entry: -1 })}>${t('Anywhere')}</button>
              ${districts.slice(0, 40).map((e, i) => html`<button class=${'bo-chip' + (c.entry === i ? ' on' : '')} onClick=${() => choose({ entry: i })}>${entryName(e)}</button>`)}
            </div>`}
      </${Step}>

      <${Step} n="2" title="Unit" hint="Which calls dispatch sends you." class="bo-units">
        <div class="bo-unit-list">
          ${UNITS.map((x) => html`<button type="button" class=${'bo-unit' + (x.id === unit ? ' on' : '')} onClick=${() => setUnit(x.id)}>
            <span class="bo-unit-icon"><${Icon} name=${x.icon} /></span>
            <span class="bo-unit-body"><b>${t(x.title)}</b><small>${t(x.text)}</small>
              <span class="bo-tags">${x.calls.map((k) => html`<em>${t(k)}</em>`)}</span></span>
          </button>`)}
        </div>
      </${Step}>

      <${Step} n="3" title="Vehicle" hint=${police.length ? 'Police vehicles found in your installation.' : 'No police vehicle found: any vehicle will do.'} class="bo-vehicles">
        <div class="bo-vsearch">
          <input placeholder=${t('Search')} value=${query} onInput=${(e) => setQuery(e.target.value)} />
          ${police.length > 0 && html`<button class=${'bo-chip' + (allVehicles ? ' on' : '')} onClick=${() => setAll(!allVehicles)}>${t('Show all')}</button>`}
        </div>
        <div class="bo-vlist">
          ${!s.vehicles ? html`<div class="bo-muted"><${Spinner} /> ${t('Reading the vehicles…')}</div>`
            : shown.map((v) => html`<button type="button" class=${'bo-veh' + (v.file === c.bus ? ' on' : '')} onClick=${() => choose({ bus: v.file, paint: '', number: '', hof_manual: false })}>
              <${Icon} name=${isPolice(v) ? 'shield' : 'car'} />
              <span><b>${v.name}</b><small>${v.manufacturer || ''}</small></span>
            </button>`)}
        </div>
      </${Step}>

      <${Step} n="4" title="Shift" hint="When you go out, and how busy the streets are." class="bo-when">
        <div class="bo-shifts">
          ${SHIFTS.map((x) => html`<button type="button" class=${'bo-shiftcard bo-' + x.id + (x.id === shift ? ' on' : '')} onClick=${() => setShift(x.id)}>
            <b>${t(x.title)}</b><small>${x.hours}</small></button>`)}
        </div>
        <div class="bo-seg">
          ${TRAFFIC.map(([id, label]) => html`<button class=${id === traffic ? 'on' : ''} onClick=${() => setTraffic(id)}>${t(label)}</button>`)}
        </div>
        <label class="bo-check"><input type="checkbox" checked=${!!c.on_foot} onChange=${(e) => choose({ on_foot: e.target.checked })} /> ${t('Start on foot at the station')}</label>
      </${Step}>
    </div>

    <div class="bo-go">
      <div class="bo-summary">
        <span><${Icon} name="shield" /> ${callsign || '17-01'}</span>
        <span>${t(u.title)}</span>
        <span>${m ? m.friendly || m.name : t('No area')}</span>
        <span>${veh ? veh.name : t('No vehicle')}</span>
        <span>${t(sh.title)}</span>
      </div>
      <button class="bo-start" disabled=${starting} onClick=${go}>
        <span class="bo-start-glow"></span>${starting ? t('Starting…') : t('START SHIFT')}
      </button>
    </div>
    ${picking && html`<${MapPicker} onClose=${() => setPicking(false)} />`}
  </div>`;
}
