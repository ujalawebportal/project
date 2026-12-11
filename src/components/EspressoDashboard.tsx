import { useEffect, useMemo, useState } from 'react';
import { Bell, CalendarCheck2, Coins, MoreVertical, ReceiptText, ShieldCheck, UserPlus, Wallet, ArrowUpRight } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useSession } from '@/lib/sessionContext';
import { supabase } from '@/lib/supabase';
import { designationFor } from '@/lib/staffCertificates';
import { todayKey } from '@/lib/attendance';
import { fetchStaffAttendanceSummary, type StaffAttendanceSummary } from '@/lib/staffQrAttendance';
import type { Student } from '@/lib/schoolTypes';
import { SchoolLogo } from '@/components/SchoolLogo';
import { WallOfFame } from '@/components/WallOfFame';
import { StickyNotesWidget } from '@/components/StickyNotesWidget';
import { PrincipalMessageEditor } from '@/components/PrincipalMessageEditor';
import { AdminBroadcastComposer } from '@/components/AdminBroadcastComposer';
import type { PendingApprovalCounts } from '@/lib/pendingApprovals';
import type { View } from '@/App';

type Counts = { present: number; absent: number; late: number; active: number };

type RecentPayment = {
  id: string;
  amount: number;
  created_at: string;
  student: { full_name: string; class_name: string | null; section_name: string | null } | null;
};

// Attendance trend for the statistic card: the last six school days, one point per day.
type TrendPoint = { label: string; presentPercent: number; absent: number };

function smoothPath(values: number[], width: number, height: number, pad: number): string {
  if (values.length < 2) return '';
  const min = Math.min(...values);
  const max = Math.max(...values);
  const span = max - min || 1;
  const step = (width - pad * 2) / (values.length - 1);
  const points = values.map((value, index) => ({
    x: pad + index * step,
    y: pad + (1 - (value - min) / span) * (height - pad * 2),
  }));
  let path = `M ${points[0].x} ${points[0].y}`;
  for (let i = 0; i < points.length - 1; i += 1) {
    const current = points[i];
    const next = points[i + 1];
    const midX = (current.x + next.x) / 2;
    path += ` C ${midX} ${current.y}, ${midX} ${next.y}, ${next.x} ${next.y}`;
  }
  return path;
}

function money(value: number): string {
  return `Rs ${Math.round(value).toLocaleString('en-PK')}`;
}

export function EspressoDashboard({ students, counts, loading, onNavigate, pendingApprovals, onToast, canEditWall }: {
  students: Student[];
  counts: Counts;
  loading: boolean;
  onNavigate: (view: View) => void;
  pendingApprovals?: PendingApprovalCounts | null;
  onToast: (message: string) => void;
  canEditWall?: boolean;
}) {
  const { profile } = useAuth();
  const { selectedSession } = useSession();
  const [staffSummary, setStaffSummary] = useState<StaffAttendanceSummary | null>(null);
  const [trend, setTrend] = useState<TrendPoint[]>([]);
  const [recentPayments, setRecentPayments] = useState<RecentPayment[]>([]);

  useEffect(() => { void fetchStaffAttendanceSummary(todayKey()).then(setStaffSummary); }, []);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      const since = new Date();
      since.setDate(since.getDate() - 13);
      const { data } = await supabase
        .from('school_attendance')
        .select('attendance_date, status')
        .gte('attendance_date', since.toISOString().slice(0, 10));
      if (cancelled || !Array.isArray(data)) return;
      const byDay = new Map<string, { present: number; absent: number; total: number }>();
      for (const row of data as { attendance_date: string; status: string }[]) {
        const day = byDay.get(row.attendance_date) ?? { present: 0, absent: 0, total: 0 };
        day.total += 1;
        if (row.status === 'present') day.present += 1;
        if (row.status === 'absent') day.absent += 1;
        byDay.set(row.attendance_date, day);
      }
      const days = [...byDay.entries()].sort(([a], [b]) => a.localeCompare(b)).slice(-6);
      setTrend(days.map(([date, day]) => ({
        label: new Date(`${date}T00:00:00`).toLocaleDateString(undefined, { day: 'numeric', month: 'short' }),
        presentPercent: day.total ? Math.round((day.present / day.total) * 100) : 0,
        absent: day.absent,
      })));
    })();
    return () => { cancelled = true; };
  }, []);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      const { data } = await supabase
        .from('school_fee_transactions')
        .select('id, amount, created_at, student:student_id(full_name, class_name, section_name)')
        .eq('kind', 'payment')
        .order('created_at', { ascending: false })
        .limit(3);
      if (cancelled || !Array.isArray(data)) return;
      setRecentPayments(data as unknown as RecentPayment[]);
    })();
    return () => { cancelled = true; };
  }, []);

  const totalMarked = counts.present + counts.absent + counts.late;
  const presentPercent = totalMarked ? Math.round((counts.present / totalMarked) * 100) : 0;
  const pendingDues = useMemo(
    () => students.filter((student) => student.status === 'active').reduce((sum, student) => sum + (student.fee_balance || 0), 0),
    [students],
  );
  const initials = (profile?.full_name ?? '').split(' ').map((word) => word[0]).join('').slice(0, 2).toUpperCase();
  const sessionLabel = selectedSession?.session_name ?? 'Current session';

  const trendLabels = trend.map((point) => point.label);
  const presentPath = smoothPath(trend.map((point) => point.presentPercent), 680, 140, 14);
  const absentPath = smoothPath(trend.map((point) => point.absent), 680, 140, 14);
  const latest = trend[trend.length - 1];

  const quickActions: { label: string; icon: typeof Wallet; view: View }[] = [
    { label: 'Collect', icon: Wallet, view: 'fees' },
    { label: 'Admit', icon: UserPlus, view: 'admission' },
    { label: 'Receipt', icon: ReceiptText, view: 'reports' },
    { label: 'Notice', icon: Bell, view: 'sms' },
  ];

  return (
    <div className="page dashboard-page esp-page">
      <div className="flex flex-col gap-6 min-w-0">
        <HolidayBannerSlot />
        <header className="flex items-center justify-between gap-4 flex-wrap">
          <div className="flex items-center gap-3">
            <span className="w-11 h-9 rounded-lg bg-[#e87a3e]/20 border border-[#e87a3e]/50 grid place-items-center text-[#f0a06a]">
              <CalendarCheck2 size={18} />
            </span>
            <h1 className="font-['Plus_Jakarta_Sans'] text-2xl font-extrabold tracking-tight text-white m-0">Ujala Dashboard</h1>
          </div>
          <span className="esp-pill">{sessionLabel}</span>
        </header>

        <section className="esp-card esp-kpi-strip" aria-label="Key school numbers">
          <div className="esp-kpi">
            <span className="esp-kpi-icon"><Wallet size={19} /></span>
            <div className="min-w-0">
              <span className="esp-kpi-label">Fees collected</span>
              <span className="esp-kpi-value">{loading ? '—' : `${counts.active} enrolled`}</span>
            </div>
          </div>
          <div className="esp-kpi">
            <span className="esp-kpi-icon"><ShieldCheck size={19} /></span>
            <div className="min-w-0">
              <span className="esp-kpi-label">Present today</span>
              <span className="esp-kpi-value">{loading ? '—' : `${presentPercent}%`}</span>
            </div>
          </div>
          <div className="esp-kpi">
            <span className="esp-kpi-icon"><Coins size={19} /></span>
            <div className="min-w-0">
              <span className="esp-kpi-label">Pending dues</span>
              <span className="esp-kpi-value">{loading ? '—' : money(pendingDues)}</span>
            </div>
          </div>
        </section>

        <section className="flex flex-col gap-3" aria-label="Attendance statistics">
          <div className="flex items-center justify-between gap-3 flex-wrap">
            <h2 className="font-['Plus_Jakarta_Sans'] text-lg font-bold text-white m-0">Statistic</h2>
            <span className="esp-pill">Last 6 school days</span>
          </div>
          <div className="esp-card-amber p-5 flex flex-col gap-4 relative">
            <div className="flex flex-wrap items-start justify-between gap-4">
              <div>
                <h3 className="font-['Plus_Jakarta_Sans'] text-base font-semibold text-white m-0">Attendance pulse</h3>
                <p className="text-[13px] text-[#a39e9a] m-0 mt-1">Present share and absentees across recent school days</p>
              </div>
              <div className="flex flex-col items-end gap-1">
                <span className="flex items-center gap-2 text-xs text-[#e8e2dd]"><i className="w-2 h-2 rounded-full bg-[#38bdf8] inline-block" /> Absentees</span>
                <span className="flex items-center gap-2 text-xs text-[#e8e2dd]"><i className="w-2 h-2 rounded-full bg-[#e87a3e] inline-block" /> Present %</span>
              </div>
            </div>
            <div className="relative w-full pt-10 pb-2">
              {latest ? (
                <div className="esp-chart-tooltip left-[16%] top-0">
                  <span className="esp-tooltip-dot bg-[#e87a3e]"><CalendarCheck2 size={12} /></span>
                  <div className="flex flex-col">
                    <span className="text-[11px] text-[#a39e9a] leading-none">{latest.label}</span>
                    <span className="text-xs font-bold text-white tabular-nums">{latest.presentPercent}% present</span>
                  </div>
                </div>
              ) : null}
              <svg viewBox="0 0 680 140" className="w-full h-36 overflow-visible" aria-label="Attendance trend chart">
                {absentPath ? <path d={absentPath} fill="none" stroke="rgba(56, 189, 248, 0.85)" strokeWidth={2.5} strokeLinecap="round" /> : null}
                {presentPath ? <path d={presentPath} fill="none" stroke="#e87a3e" strokeWidth={3.5} strokeLinecap="round" /> : null}
              </svg>
              <div className={`grid text-center pt-2 ${trendLabels.length ? '' : 'hidden'}`} style={{ gridTemplateColumns: `repeat(${Math.max(trendLabels.length, 1)}, 1fr)` }}>
                {trendLabels.map((label) => <span key={label} className="text-[11px] text-[#a39e9a]">{label}</span>)}
              </div>
              {trendLabels.length === 0 ? <p className="text-xs text-[#a39e9a] text-center m-0 py-6">The trend appears once attendance is marked.</p> : null}
            </div>
          </div>
        </section>

        <section className="grid grid-cols-1 md:grid-cols-2 gap-5" aria-label="Today's goals">
          <div className="esp-card p-5 flex flex-col gap-3">
            <span className="text-3xl font-extrabold text-white font-['Plus_Jakarta_Sans'] tabular-nums">{presentPercent}%</span>
            <div className="w-full h-2 rounded-full bg-white/10 overflow-hidden">
              <div className="h-full rounded-full bg-[#e87a3e]" style={{ width: `${presentPercent}%` }} />
            </div>
            <span className="text-xs text-[#a39e9a]">{loading ? 'Loading…' : `${counts.present} present · ${counts.absent} absent · ${counts.late} late`}</span>
          </div>
          <div className="esp-card p-5 flex flex-col gap-3">
            <span className="text-3xl font-extrabold text-white font-['Plus_Jakarta_Sans'] tabular-nums">{staffSummary ? staffSummary.checkedIn : '—'}</span>
            <div className="w-full h-2 rounded-full bg-white/10 overflow-hidden">
              <div className="h-full rounded-full bg-[#34d399]" style={{ width: '82%' }} />
            </div>
            <span className="text-xs text-[#a39e9a]">Staff checked in · {staffSummary?.present ?? 0} present, {staffSummary?.late ?? 0} late</span>
          </div>
        </section>

        <section className="flex flex-col gap-3">
          <div className="flex items-center justify-between">
            <h2 className="font-['Plus_Jakarta_Sans'] text-base font-bold text-white m-0">Quick modules</h2>
            <button type="button" className="text-xs font-semibold text-[#f0925c] bg-transparent border-0" onClick={() => onNavigate('other')}>View all tools →</button>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
            {moduleTiles.map((tile) => (
              <button key={tile.title} type="button" className="esp-card p-4 text-left flex flex-col gap-1 hover:border-[#e87a3e]/40 transition-colors" onClick={() => onNavigate(tile.view)}>
                <span className="flex items-center justify-between text-[#e87a3e]"><tile.icon size={20} /><ArrowUpRight size={15} className="text-[#a39e9a]" /></span>
                <strong className="text-sm text-white font-['Plus_Jakarta_Sans']">{tile.title}</strong>
                <span className="text-[11px] text-[#a39e9a]">{tile.description}</span>
              </button>
            ))}
          </div>
        </section>

        <WallOfFame canEdit={canEditWall ?? false} />
        {pendingApprovals ? (
          <section className="esp-card p-5 flex flex-col gap-3">
            <div className="flex items-center justify-between">
              <h2 className="font-['Plus_Jakarta_Sans'] text-base font-bold text-white m-0">Pending approvals</h2>
              <button type="button" className="text-xs font-semibold text-[#f0925c] bg-transparent border-0" onClick={() => onNavigate('approvals')}>Open approval center →</button>
            </div>
            <p className="text-xs text-[#a39e9a] m-0">{pendingApprovals.total === 0 ? 'Nothing is waiting for your decision — every queue is clear.' : `${pendingApprovals.total} item${pendingApprovals.total === 1 ? '' : 's'} waiting across the school.`}</p>
            <div className="grid grid-cols-3 md:grid-cols-6 gap-3">
              {approvalTiles.map((tile) => (
                <button key={tile.key} type="button" className="rounded-xl border border-white/10 bg-white/[0.04] p-3 text-left hover:border-[#e87a3e]/40 transition-colors" onClick={() => onNavigate('approvals')}>
                  <strong className="block text-lg text-white font-['Plus_Jakarta_Sans']">{pendingApprovals[tile.key]}</strong>
                  <small className="text-[10px] text-[#a39e9a]">{tile.label}</small>
                </button>
              ))}
            </div>
          </section>
        ) : null}
        <PrincipalMessageEditor onToast={onToast} />
        <AdminBroadcastComposer onToast={onToast} />
        <StickyNotesWidget onToast={onToast} />
      </div>

      <aside className="flex flex-col gap-5 min-w-0">
        <div className="esp-card p-5 flex flex-col gap-5">
          <div className="flex items-center justify-between">
            <button type="button" aria-label="Notifications" className="w-9 h-9 rounded-full bg-white/[0.06] grid place-items-center text-[#e8e2dd] hover:bg-white/[0.12] transition-colors border-0" onClick={() => onNavigate('approvals')}>
              <Bell size={16} />
            </button>
            <button type="button" aria-label="Account options" className="w-9 h-9 rounded-full bg-white/[0.06] grid place-items-center text-[#e8e2dd] hover:bg-white/[0.12] transition-colors border-0" onClick={() => onNavigate('settings')}>
              <MoreVertical size={16} />
            </button>
          </div>
          <div className="flex flex-col items-center text-center gap-2">
            <div className="w-16 h-16 rounded-full bg-[#f5c8aa] border-2 border-white/30 grid place-items-center text-[#8c5f4d] font-['Plus_Jakarta_Sans'] font-extrabold overflow-hidden">
              {profile?.photo_url ? <img src={profile.photo_url} alt={profile.full_name} className="w-full h-full object-cover" /> : initials}
            </div>
            <span className="esp-pill text-[11px]">{designationFor(profile?.role)}</span>
            <h2 className="font-['Plus_Jakarta_Sans'] text-base font-bold text-white m-0">{profile?.full_name ?? '—'}</h2>
          </div>
          <div className="grid grid-cols-4 gap-2 text-center">
            {quickActions.map((action) => (
              <button key={action.label} type="button" className="esp-quick" onClick={() => onNavigate(action.view)}>
                <span className="esp-quick-icon"><action.icon size={17} /></span>
                <span>{action.label}</span>
              </button>
            ))}
          </div>
          <div className="esp-pass flex flex-col justify-between gap-6 relative overflow-hidden">
            <div className="flex items-center justify-between">
              <span className="text-[11px] font-bold tracking-widest text-white/90">UJALA PASS</span>
              <div className="flex items-center gap-2">
                <span className="w-8 h-8 rounded-full bg-white/15 border border-white/40 grid place-items-center overflow-hidden"><SchoolLogo alt="School" /></span>
                <Coins size={17} className="text-white/90" />
              </div>
            </div>
            <div className="flex items-end justify-between gap-2">
              <div className="flex flex-col">
                <span className="text-[11px] text-white/85">Outstanding dues</span>
                <span className="font-['Plus_Jakarta_Sans'] text-lg font-extrabold text-white tabular-nums">{loading ? '—' : money(pendingDues)}</span>
              </div>
              <div className="flex flex-col items-end">
                <span className="text-[11px] text-white/75">Session</span>
                <span className="text-xs font-bold text-white tabular-nums">{sessionLabel}</span>
              </div>
            </div>
          </div>
        </div>

        <div className="flex flex-col gap-3">
          <h2 className="font-['Plus_Jakarta_Sans'] text-base font-bold text-white m-0">Last transaction</h2>
          <div className="esp-card p-4 flex flex-col gap-3">
            {recentPayments.length === 0 ? (
              <p className="text-xs text-[#a39e9a] m-0">Recent fee receipts will appear here.</p>
            ) : recentPayments.map((payment) => (
              <div key={payment.id} className="flex items-center justify-between gap-3">
                <div className="flex items-center gap-3 min-w-0">
                  <div className="w-10 h-10 rounded-full bg-[#e87a3e]/20 border border-[#e87a3e]/40 grid place-items-center text-xs font-bold text-white shrink-0">
                    {payment.student?.full_name?.split(' ').map((word) => word[0]).join('').slice(0, 2).toUpperCase()}
                  </div>
                  <div className="flex flex-col min-w-0">
                    <span className="text-xs font-bold text-white truncate">{payment.student?.full_name ?? 'Receipt'}</span>
                    <span className="text-[11px] text-[#a39e9a] truncate">{[payment.student?.class_name, payment.student?.section_name].filter(Boolean).join('-')} · {new Date(payment.created_at).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' })}</span>
                  </div>
                </div>
                <span className="esp-pill text-[#e87a3e] border-[#e87a3e]/40 bg-[#e87a3e]/15 tabular-nums shrink-0">+{money(payment.amount)}</span>
              </div>
            ))}
            <button type="button" className="rounded-xl px-4 py-3 flex items-center justify-between text-[#e8e2dd] bg-white/[0.04] border border-white/10 hover:bg-white/[0.08] transition-colors" onClick={() => onNavigate('fees')}>
              <span className="text-xs font-bold">See all transactions</span>
              <ArrowUpRight size={15} />
            </button>
          </div>
        </div>
      </aside>
    </div>
  );
}

const moduleTiles: { title: string; description: string; icon: typeof Wallet; view: View }[] = [
  { title: 'New admission', description: 'Add a learner to the roster', icon: UserPlus, view: 'admission' },
  { title: 'Daily attendance', description: 'Mark and review the register', icon: CalendarCheck2, view: 'attendance' },
  { title: 'Fee management', description: 'Collect fees and track dues', icon: Coins, view: 'fees' },
  { title: 'Examination', description: 'Marks, results and report cards', icon: ReceiptText, view: 'exams' },
  { title: 'Staff management', description: 'Logins, payroll and profiles', icon: ShieldCheck, view: 'staff' },
  { title: 'Reports', description: 'School-wide summaries', icon: Wallet, view: 'reports' },
];

// The holiday banner styles itself from the document theme attribute, so it is
// mounted as-is rather than given an espresso-specific variant.
import { HolidayTomorrowBanner } from '@/components/HolidayTomorrowBanner';
function HolidayBannerSlot() {
  return <HolidayTomorrowBanner />;
}

const approvalTiles: { key: keyof Omit<import('@/lib/pendingApprovals').PendingApprovalCounts, 'total'>; label: string }[] = [
  { key: 'concessions', label: 'Fee concessions' },
  { key: 'gate_passes', label: 'Half-day passes' },
  { key: 'live_classes', label: 'Live classes' },
  { key: 'gallery', label: 'Media approvals' },
  { key: 'withdrawals', label: 'Withdrawals & SLC' },
  { key: 'certificates', label: 'Certificates' },
];
