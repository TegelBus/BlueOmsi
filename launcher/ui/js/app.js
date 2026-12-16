// The launcher's frame: the menu on the left, the page beside it, messages in the corner.

import { html, render, useState, useEffect } from '../vendor/preact-htm.js';
import { useStore, set, S, remembered, remember } from './store.js';
import { t, plainText } from './i18n.js';
import { Icon } from './icons.js';
import { Spinner } from './ui.js';
import { boot, installMod, jobRunning, fitWindow } from './data.js';
import { DrivePage } from './pages/drive.js';
import { DepotPage } from './pages/depot.js';
import { MultiplayerPage } from './pages/multiplayer.js';
import { ProfilePage } from './pages/profile.js';
import { ModsPage } from './pages/mods.js';
import { PluginsPage } from './pages/plugins.js';
import { TroubleshootPage, problems } from './pages/troubleshoot.js';
import { SettingsPage } from './pages/settings.js';
import { ControlsPage } from './pages/controls.js';
import { GamesPage } from './pages/games.js';
import { TutorialsPage } from './pages/tutorials.js';
import { AddonsPage } from './pages/addons.js';
import { TimetablePage } from './pages/timetable.js';
import { ShiftPage } from './pages/shift.js';
import { SetupPage } from './pages/setup.js';
import { MobileApp } from './mobile/mobile.js';
import { Onboarding } from './mobile/onboarding.js';
import { GameEndDialogs, watchGameEnds } from './crash.js';
import { UpdateDialog, startUpdates } from './updates.js';
import { ChangelogDialog } from './changelog.js';
import { onPhone, onDrop, inTauri, call } from './api.js';

// (the phone app, or `?phone` for a look at it in a browser)
const PHONE = onPhone || new URLSearchParams(location.search).has('phone');
if (PHONE) document.documentElement.classList.add('phone');

const GROUPS = [
  ['Duty', [['shift', 'Shift', 'shield', ShiftPage], ['multiplayer', 'Patrol together', 'users', MultiplayerPage], ['games', 'Running games', 'gamepad', GamesPage]]],
  ['Content', [['mods', 'Mods', 'puzzle', ModsPage], ['plugins', 'Plugins', 'power', PluginsPage], ['addons', 'Add-ons', 'globe', AddonsPage]]],
  ['Options', [['settings', 'Settings', 'sliders', SettingsPage], ['controls', 'Controls', 'keyboard', ControlsPage], ['setup', 'Setup', 'folder', SetupPage]]],
  ['Help', [['tutorials', 'Tutorials', 'book', TutorialsPage], ['troubleshoot', 'Troubleshooting', 'alert', TroubleshootPage]]],
];

const PAGES = [...GROUPS.flatMap(([, pages]) => pages), ['profile', 'Profile', 'user', ProfilePage], ['drive', 'Drive', 'bus', DrivePage], ['depot', 'Depot', 'garage', DepotPage], ['timetable', 'Timetable', 'clock', TimetablePage]];
// (the shift screen first: it is where the launcher opens)
PAGES.sort((a, b) => (a[0] === 'shift' ? -1 : b[0] === 'shift' ? 1 : 0));

// BlueOmsi's shell: a command bar on top (badge, tabs, officer), a status strip below - a
// police terminal rather than a sidebar.
const TABS = [
  ['shift', 'Shift', 'shield', ShiftPage],
  ['multiplayer', 'Patrol together', 'users', MultiplayerPage],
  ['games', 'Active', 'gamepad', GamesPage],
  ['mods', 'Mods', 'puzzle', ModsPage],
  ['plugins', 'Plugins', 'power', PluginsPage],
  ['addons', 'Add-ons', 'globe', AddonsPage],
];
const TOOLS = [
  ['settings', 'Settings', 'sliders', SettingsPage],
  ['controls', 'Controls', 'keyboard', ControlsPage],
  ['setup', 'Setup', 'folder', SetupPage],
  ['tutorials', 'Tutorials', 'book', TutorialsPage],
  ['troubleshoot', 'Troubleshooting', 'alert', TroubleshootPage],
];

function CommandBar() {
  const s = useStore();
  const running = s.poll.instances?.length || 0;
  const installing = s.poll.jobs?.filter(jobRunning).length || 0;
  const issues = problems(s).length;
  const p = s.profile;
  const name = s.config?.profile || '';
  return html`<header class="cmd-bar">
    <div class="cmd-badge" onClick=${() => set({ page: 'shift' })}>
      <img src="logo.svg" alt="" />
      <div><b>BLUE<i>OMSI</i></b><small>${t('Precinct terminal')} · v${s.boot?.version || ''}</small></div>
    </div>
    <nav class="cmd-tabs">
      ${TABS.map(([id, label, icon]) => {
        const count = id === 'games' ? running : id === 'mods' ? installing : 0;
        return html`<button class=${'cmd-tab' + (s.page === id ? ' on' : '')} onClick=${() => set({ page: id })}>
          <${Icon} name=${icon} /><span>${t(label)}</span>${count > 0 && html`<em>${count}</em>`}
        </button>`;
      })}
    </nav>
    <div class="cmd-tools">
      ${TOOLS.map(([id, label, icon]) => html`<button class=${'cmd-tool' + (s.page === id ? ' on' : '')} onClick=${() => set({ page: id })} title=${t(label)}>
        <${Icon} name=${icon} />${id === 'troubleshoot' && issues > 0 && html`<em>${issues}</em>`}
      </button>`)}
      <button class=${'cmd-officer' + (s.page === 'profile' ? ' on' : '')} onClick=${() => set({ page: 'profile' })} title=${t('Profile')}>
        <span class="cmd-avatar">${(name[0] || '?').toUpperCase()}</span>
        <span><b>${name ? t('Ofc. {name}', { name }) : t('No officer')}</b><small>${p ? t('Service level {n}', { n: p.level }) : t('Choose a profile')}</small></span>
      </button>
    </div>
  </header>`;
}

function StatusStrip() {
  const s = useStore();
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 1000);
    return () => clearInterval(id);
  }, []);
  const running = s.poll.instances?.length || 0;
  const pad = (n) => String(n).padStart(2, '0');
  return html`<footer class="cmd-status">
    <span class="ok"><i></i>${t('System online')}</span>
    <span>${t('CH 1 · Dispatch')}</span>
    <span>${running ? t('{n} unit(s) on patrol', { n: running }) : t('No units on patrol')}</span>
    <span class="grow"></span>
    <span class="mono">${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}</span>
    <span class="mono clock">${pad(now.getHours())}:${pad(now.getMinutes())}:${pad(now.getSeconds())}</span>
  </footer>`;
}

function Toasts() {
  const s = useStore();
  return html`<div class="toasts">${s.toasts.map((x) => html`<div class=${'toast ' + x.kind}><${Icon} name=${x.kind === 'error' ? 'alert' : x.kind === 'ok' ? 'check' : 'info'} /><div class="selectable">${x.text}</div></div>`)}</div>`;
}

function useFocused() {
  const [focused, setFocused] = useState(() => document.hasFocus());
  useEffect(() => {
    const on = () => setFocused(true);
    const off = () => setFocused(false);
    addEventListener('focus', on);
    addEventListener('blur', off);
    return () => {
      removeEventListener('focus', on);
      removeEventListener('blur', off);
    };
  }, []);
  return focused;
}

function App() {
  const s = useStore();
  const focused = useFocused();
  if (!s.ready) {
    return html`<div class="splash">${s.errors.boot ? html`<div class="notice danger" style="max-width:520px">${s.errors.boot}</div>` : html`<${Spinner} />`}</div>`;
  }
  if (PHONE) return html`${s.onboarding ? html`<${Onboarding} />` : html`<${MobileApp} />`}<${GameEndDialogs} /><${UpdateDialog} /><${Toasts} />`;
  const page = PAGES.find((x) => x && x[0] === s.page) || PAGES[0];
  const Page = page[3];
  const resting = !s.boot?.selftest && s.settings?.launcher_rest !== false && s.poll.instances?.length > 0 && !focused;
  return html`<div class="shell bo-shell">
    <${CommandBar} />
    <main class="main">
      <div class=${'page page-' + page[0]} key=${s.page} hidden=${resting}><${Page} /></div>
      ${resting && html`<div class="splash resting"><${Icon} name="shield" size=${40} /><p>${t('The launcher rests while you drive, so that the game has the graphics card to itself. It is back as soon as the game ends.')}</p></div>`}
    </main>
    <${StatusStrip} />
    <${GameEndDialogs} />
    <${UpdateDialog} />
    <${ChangelogDialog} />
    <${Toasts} />
  </div>`;
}

plainText(document.body);
fitWindow();
let fitting = 0;
addEventListener('resize', () => {
  clearTimeout(fitting);
  fitting = setTimeout(fitWindow, 100);
});
render(html`<${App} />`, document.getElementById('app'));
// (the launcher's watch for a window that stays empty waits for this first frame, #2713)
if (inTauri) requestAnimationFrame(() => call('page_ready').catch(() => {}));
watchGameEnds();
onDrop(
  (paths) => {
    if (!S.ready || S.page === 'setup') return;
    set({ page: 'mods' });
    paths.forEach(installMod);
  },
  (over) => over !== S.dropOver && set({ dropOver: over }),
);
boot()
  .then(() => (S.boot?.selftest ? import('./selftest.js').then((m) => m.selftest()) : startUpdates()))
  .catch((e) => set({ errors: { ...S.errors, boot: String(e.message || e) } }));

// (the page follows the system's light or dark look when asked to)
matchMedia('(prefers-color-scheme: light)').addEventListener('change', () => import('./data.js').then((d) => d.applyTheme()));
