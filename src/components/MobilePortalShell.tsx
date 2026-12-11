import { useEffect, useState, type ReactNode } from 'react';
import { ChevronRight, Home, KeyRound, LayoutGrid, LogOut, Menu, Search, User, X } from 'lucide-react';
import { SchoolLogo } from '@/components/SchoolLogo';

export function useIsMobile() {
  const [isMobile, setIsMobile] = useState(() => window.matchMedia('(max-width: 767px)').matches);

  useEffect(() => {
    const query = window.matchMedia('(max-width: 767px)');
    const onChange = (event: MediaQueryListEvent) => setIsMobile(event.matches);
    query.addEventListener('change', onChange);
    return () => query.removeEventListener('change', onChange);
  }, []);

  return isMobile;
}

type MobileNavItem = { label: string; icon: typeof LayoutGrid; view: string };

const TILE_SUBTITLES: Record<string, string> = {
  dashboard: 'Overview', students: 'Find a student', admission: 'New student', sections: 'Classes',
  attendance: 'Register', fees: 'Vouchers & dues', homework: 'Daily diary', liveclasses: 'Online rooms',
  gallery: 'Photos & videos', exams: 'Results', booklist: 'Books & uniform', ptm: 'Meetings',
  behavior: 'Conduct notes', utility: 'Timetable & events', myattendance: 'Check-in log',
  halfday: 'Gate passes', sms: 'Alerts', promotions: 'Next class', withdrawals: 'Leavers',
  certificates: 'Issue & print', other: 'Records', reports: 'Reports', staff: 'Accounts',
  finance: 'Accounts book', settings: 'Templates', setup: 'School config', users: 'Logins',
  approvals: 'Decisions', audit: 'Activity trail', parentinbox: 'Messages', syllabus: 'Progress',
  staffmeetings: 'Minutes', papers: 'Papers', teacherdiary: 'Diary',
};

const TILE_TONES = [
  'linear-gradient(150deg, #5B8DEF, #3B62D9)',
  'linear-gradient(150deg, #8B5CF6, #6242D8)',
  'linear-gradient(150deg, #2FB585, #1D8F66)',
  'linear-gradient(150deg, #F59E5B, #DD7A2E)',
  'linear-gradient(150deg, #EF5B8D, #C93B67)',
  'linear-gradient(150deg, #38B6E0, #2286B4)',
  'linear-gradient(150deg, #7C8BF0, #4F5FE1)',
  'linear-gradient(150deg, #E0B23F, #BE8E22)',
];

// The mobile-only skin for non-admin roles. Every page — the overview, each module
// and the tools a role opens from the drawer — is rendered inside this shell, so the
// dark navy header, the curved divider, the tile grid and the curved bottom bar stay
// consistent everywhere. It is mounted only below 768px and never for administrators.
export function MobilePortalShell({ profile, roleLabel, navItems, activeView, onNavigate, onSignOut, onChangePassword, isPortal, headerExtras, welcomeSubtitle, welcomeAction, children }: {
  profile: { full_name: string; role: string; photo_url?: string | null };
  roleLabel: string;
  navItems: MobileNavItem[];
  activeView: string;
  onNavigate: (view: string) => void;
  onSignOut: () => void;
  onChangePassword: () => void;
  isPortal: boolean;
  headerExtras?: ReactNode;
  welcomeSubtitle?: string;
  welcomeAction?: { label: string; onClick: () => void };
  children: ReactNode;
}) {
  const [menuOpen, setMenuOpen] = useState(false);
  const [profileOpen, setProfileOpen] = useState(false);
  const [term, setTerm] = useState('');

  const initials = profile.full_name.split(' ').map((word) => word[0]).join('').slice(0, 2).toUpperCase();
  const needle = term.trim().toLowerCase();
  const tiles = needle ? navItems.filter((item) => item.label.toLowerCase().includes(needle)) : navItems;
  const activeLabel = navItems.find((item) => item.view === activeView)?.label ?? 'Portal';
  const isHome = activeView === 'dashboard' || needle.length > 0;

  const go = (view: string) => {
    setMenuOpen(false);
    setTerm('');
    onNavigate(view);
  };

  return (
    <div className="pm-root">
      <div className="pm-header">
        <div className="pm-topbar">
          <div className="pm-brand"><SchoolLogo alt="SchoolDesk" /></div>
          <button className="pm-notch" type="button" aria-label="Open profile" onClick={() => setProfileOpen(true)}>{initials}</button>
          <button className="pm-burger" type="button" aria-label="Open menu" onClick={() => setMenuOpen(true)}><Menu size={20} /></button>
        </div>
        <label className="pm-search">
          <Search size={16} />
          <input value={term} onChange={(event) => setTerm(event.target.value)} placeholder="Search…" />
        </label>
        {headerExtras}
        <div className="pm-welcome">
          {profile.photo_url
            ? <img className="pm-welcome-avatar" src={profile.photo_url} alt="" />
            : <div className="pm-welcome-avatar">{initials}</div>}
          <div className="pm-welcome-copy">
            <span className="pm-welcome-role">{roleLabel}</span>
            <strong>Welcome, {profile.full_name}</strong>
            <p>{welcomeSubtitle ?? (isPortal ? 'Your attendance, homework, fees and results in one place.' : 'Your modules and daily tools, always in sync with the school.')}</p>
            <button
              type="button"
              className="pm-welcome-action"
              onClick={welcomeAction ? welcomeAction.onClick : () => setMenuOpen(true)}
            >
              {welcomeAction ? welcomeAction.label : 'All modules'}
            </button>
          </div>
        </div>
      </div>
      <svg className="pm-curve" viewBox="0 0 375 34" preserveAspectRatio="none" aria-hidden="true">
        <path d="M0,34 H375 V6 C305,24 285,4 205,12 C125,20 85,30 0,8 Z" fill="#E4E6F1" />
        <path d="M0,8 C85,30 125,20 205,12 C285,4 305,24 375,6" fill="none" stroke="rgba(255,255,255,0.9)" strokeWidth="2.5" />
      </svg>

      <main className="pm-body">
        {isHome && (
          <div className="pm-tiles">
            {tiles.map((item, index) => {
              const Icon = item.icon;
              return (
                <button
                  key={item.view}
                  type="button"
                  className={`pm-tile${item.view === activeView ? ' pm-tile-active' : ''}`}
                  onClick={() => go(item.view)}
                >
                  <span className="pm-tile-icon" style={{ background: TILE_TONES[index % TILE_TONES.length] }}><Icon size={21} /></span>
                  <strong>{item.label}</strong>
                  <small>{TILE_SUBTITLES[item.view] ?? 'Open'}</small>
                </button>
              );
            })}
            {tiles.length === 0 && <p className="pm-empty">Nothing matches “{term}”.</p>}
          </div>
        )}
        <div className="pm-page">
          {!isHome && (
            <div className="pm-page-head">
              <button className="pm-back" type="button" aria-label="Back to overview" onClick={() => go('dashboard')}><ChevronRight size={18} style={{ transform: 'rotate(180deg)' }} /></button>
              <strong>{needle ? 'Search results' : activeLabel}</strong>
            </div>
          )}
          {children}
        </div>
      </main>

      <nav className="pm-bottom" aria-label="Quick navigation">
        <button type="button" className={activeView === 'dashboard' ? 'active' : ''} onClick={() => go('dashboard')}><Home size={20} /><span>Home</span></button>
        <button type="button" className="pm-bottom-center" aria-label="Open menu" onClick={() => setMenuOpen(true)}><LayoutGrid size={22} /></button>
        <button type="button" onClick={() => setProfileOpen(true)}><User size={20} /><span>Profile</span></button>
      </nav>

      {menuOpen && (
        <div className="pm-drawer-root">
          <div className="pm-overlay" onClick={() => setMenuOpen(false)} />
          <aside className="pm-drawer" role="dialog" aria-label="All pages">
            <button className="pm-drawer-close" type="button" aria-label="Close menu" onClick={() => setMenuOpen(false)}><X size={18} /></button>
            <div className="pm-drawer-brand"><SchoolLogo alt="SchoolDesk" /><span>SchoolDesk</span></div>
            <p className="pm-drawer-label">{roleLabel}</p>
            <nav>
              {navItems.map((item) => (
                <button key={item.view} type="button" className={`pm-drawer-item${item.view === activeView ? ' active' : ''}`} onClick={() => go(item.view)}>
                  {item.label}
                  <ChevronRight size={14} />
                </button>
              ))}
              <button type="button" className="pm-drawer-item" onClick={() => { setMenuOpen(false); onChangePassword(); }}><KeyRound size={16} /> Change password</button>
              <button type="button" className="pm-drawer-item danger" onClick={onSignOut}><LogOut size={16} /> Sign out</button>
            </nav>
          </aside>
        </div>
      )}

      {profileOpen && (
        <div className="pm-drawer-root">
          <div className="pm-overlay" onClick={() => setProfileOpen(false)} />
          <div className="pm-sheet" role="dialog" aria-label="Profile">
            <button className="pm-drawer-close" type="button" aria-label="Close" onClick={() => setProfileOpen(false)}><X size={18} /></button>
            <div className="pm-sheet-avatar">{initials}</div>
            <strong>{profile.full_name}</strong>
            <span>{roleLabel}</span>
            <button type="button" onClick={() => { setProfileOpen(false); onChangePassword(); }}><KeyRound size={15} /> Change password</button>
            <button type="button" className="danger" onClick={onSignOut}><LogOut size={15} /> Sign out</button>
          </div>
        </div>
      )}
    </div>
  );
}
