import { useEffect, useMemo, useState } from 'react';
import { CalendarCheck2, CalendarOff, DoorOpen } from 'lucide-react';
import {
  MONTH_NAMES,
  attendancePercentage,
  summariseAttendance,
  todayKey,
  type AttendanceRecord,
  type CalendarPolicy,
  DEFAULT_CALENDAR_POLICY,
} from '@/lib/attendance';
import { formatDisplayDate } from '@/lib/classOffDays';
import { fetchPortalAttendance, fetchPortalGatePasses, type PortalGatePass } from '@/lib/portalData';

const STATUS_LABELS: Record<string, string> = {
  present: 'Present',
  absent: 'Absent',
  late: 'Late',
  leave: 'Leave',
  half_day: 'Half day',
};

const STATUS_TONES: Record<string, string> = {
  present: 'paid',
  late: 'partial',
  absent: 'unpaid',
  leave: 'neutral',
  half_day: 'partial',
};

type MonthBlock = { key: string; label: string; present: number; absent: number; late: number; leave: number; half_day: number; percentage: number };

// The family's view of the register: the day-by-day record, a month-by-month tally, and the
// half-day gate passes the office has approved. Read-only throughout — a portal account can
// change nothing here.
export function PortalAttendancePanel({ studentId, studentName }: { studentId: string; studentName: string }) {
  const [records, setRecords] = useState<AttendanceRecord[]>([]);
  const [passes, setPasses] = useState<PortalGatePass[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    setLoading(true);
    void (async () => {
      const [attendance, gatePasses] = await Promise.all([
        fetchPortalAttendance(studentId),
        fetchPortalGatePasses(studentId),
      ]);
      if (!active) return;
      setRecords(attendance.records);
      setPasses(gatePasses.passes.filter((pass) => pass.approval_status === 'approved'));
      setError(attendance.error ?? gatePasses.error);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [studentId]);

  const policy: CalendarPolicy = DEFAULT_CALENDAR_POLICY;

  // The whole history at a glance.
  const overall = useMemo(() => {
    if (records.length === 0) return { total: 0, present: 0, absent: 0, late: 0, leave: 0, half_day: 0, percentage: 0 };
    const dates = records.map((row) => row.attendance_date);
    const start = dates.reduce((min, value) => (value < min ? value : min), dates[0]);
    const end = dates.reduce((max, value) => (value > max ? value : max), dates[0]);
    return summariseAttendance(records, start, end, policy, []);
  }, [records, policy]);

  // One block per calendar month, newest first, so a parent can follow the year.
  const months = useMemo<MonthBlock[]>(() => {
    const groups = new Map<string, AttendanceRecord[]>();
    for (const row of records) {
      const key = row.attendance_date.slice(0, 7);
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key)!.push(row);
    }
    return Array.from(groups.entries())
      .sort((a, b) => b[0].localeCompare(a[0]))
      .map(([key, rows]) => {
        const dates = rows.map((row) => row.attendance_date);
        const start = dates.reduce((min, value) => (value < min ? value : min), dates[0]);
        const end = dates.reduce((max, value) => (value > max ? value : max), dates[0]);
        const summary = summariseAttendance(rows, start, end, policy, []);
        const [year, month] = key.split('-');
        return {
          key,
          label: `${MONTH_NAMES[Number(month) - 1]} ${year}`,
          present: summary.present,
          absent: summary.absent,
          late: summary.late,
          leave: summary.leave,
          half_day: summary.half_day,
          percentage: summary.percentage,
        };
      });
  }, [records, policy]);

  const recent = useMemo(
    () => [...records].sort((a, b) => b.attendance_date.localeCompare(a.attendance_date)).slice(0, 60),
    [records],
  );

  const today = todayKey();

  return (
    <div className="portal-stack">
      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow">Attendance</span>
            <h2>{studentName}'s attendance</h2>
            <p className="panel-subtitle">
              The register is kept by the class teacher. A late arrival still counts as a day in school, and an
              approved leave is shown on its own.
            </p>
          </div>
          <CalendarCheck2 size={20} />
        </div>

        {error && <p className="dmc-warning">{error}</p>}

        {loading ? (
          <p className="empty-state">Loading the register…</p>
        ) : records.length === 0 ? (
          <p className="empty-state">No attendance has been marked yet. It appears here the day the teacher takes the register.</p>
        ) : (
          <>
            <div className="portal-stat-row">
              <div className="portal-stat-card strong">
                <span>Overall</span>
                <strong>{attendancePercentage(overall.present, overall.total).toFixed(1)}%</strong>
                <small>{overall.present} of {overall.total} school days</small>
              </div>
              <div className="portal-stat-card"><span>Present</span><strong>{overall.present}</strong></div>
              <div className="portal-stat-card"><span>Absent</span><strong>{overall.absent}</strong></div>
              <div className="portal-stat-card"><span>Late</span><strong>{overall.late}</strong></div>
              <div className="portal-stat-card"><span>Leave</span><strong>{overall.leave}</strong></div>
              <div className="portal-stat-card"><span>Half day</span><strong>{overall.half_day}</strong></div>
            </div>

            <h3 className="portal-sub-heading">Month by month</h3>
            <div className="table-wrap">
              <table>
                <thead>
                  <tr>
                    <th>Month</th><th className="text-right">Present</th><th className="text-right">Absent</th>
                    <th className="text-right">Late</th><th className="text-right">Leave</th><th className="text-right">Half day</th>
                    <th className="text-right">Percentage</th>
                  </tr>
                </thead>
                <tbody>
                  {months.map((month) => (
                    <tr key={month.key}>
                      <td><strong>{month.label}</strong></td>
                      <td className="text-right tabular-nums">{month.present}</td>
                      <td className="text-right tabular-nums">{month.absent}</td>
                      <td className="text-right tabular-nums">{month.late}</td>
                      <td className="text-right tabular-nums">{month.leave}</td>
                      <td className="text-right tabular-nums">{month.half_day}</td>
                      <td className="text-right tabular-nums font-semibold">{month.percentage.toFixed(1)}%</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            <h3 className="portal-sub-heading">Recent days</h3>
            <ul className="portal-day-list">
              {recent.map((row) => (
                <li key={row.attendance_date}>
                  <span>{formatDisplayDate(row.attendance_date)}</span>
                  <span className={`fee-status ${STATUS_TONES[row.status] ?? 'neutral'}`}>
                    {STATUS_LABELS[row.status] ?? row.status}
                  </span>
                </li>
              ))}
            </ul>
          </>
        )}
      </section>

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow">Half-day gate pass</span>
            <h2>Approved gate passes</h2>
            <p className="panel-subtitle">
              Passes the school office has approved for {studentName}. A pass still waiting for approval is not shown
              here until it is released.
            </p>
          </div>
          <DoorOpen size={20} />
        </div>

        {loading ? (
          <p className="empty-state">Loading gate passes…</p>
        ) : passes.length === 0 ? (
          <p className="empty-state">No half-day gate pass has been approved for {studentName}.</p>
        ) : (
          <div className="table-wrap">
            <table>
              <thead>
                <tr><th>Date</th><th>Gate pass</th><th>Leaving at</th><th>Reason</th><th>Approved by</th></tr>
              </thead>
              <tbody>
                {passes.map((pass) => (
                  <tr key={pass.id} className={pass.leave_date === today ? 'portal-row-today' : ''}>
                    <td><strong>{formatDisplayDate(pass.leave_date)}</strong></td>
                    <td className="fee-mono">{pass.gate_pass_id || '—'}</td>
                    <td>{pass.exit_time ? new Date(pass.exit_time).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit' }) : '—'}</td>
                    <td>{pass.reason || '—'}</td>
                    <td>{pass.approved_by || '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <p className="fin-hint">
        <CalendarOff size={14} /> A day the school is closed is never counted as an absence, so it does not affect the
        percentage above.
      </p>
    </div>
  );
}
