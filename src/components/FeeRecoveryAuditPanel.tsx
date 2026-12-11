import { useCallback, useEffect, useMemo, useState } from 'react';
import { TriangleAlert as AlertTriangle, BellRing, CalendarClock, Download, Loader as Loader2, PhoneCall, RefreshCw, TrendingUp, UserX } from 'lucide-react';
import { todayKey } from '@/lib/attendance';
import { fetchFeePayments, formatMoney, toCsv, downloadCsv, type FeePayment } from '@/lib/fees';
import {
  buildRecoverySummary, fetchFollowUpsSince, outcomeShortLabel,
  type FeeFollowUp,
} from '@/lib/feeFollowups';
import type { Student } from '@/lib/schoolTypes';
import { Money } from '@/components/AmountPrivacy';

const DAYS = 90;
const HIGH_DUE_FLOOR = 10000;

const stamp = (iso: string) =>
  new Date(iso).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });

// The administrator's Fee Recovery & Call Audit. It answers four questions: who owes the
// most, how much calling happened today, which promises have come due or slipped, and how
// much money actually arrived after a family was contacted.
export function FeeRecoveryAuditPanel({ students, onToast, canExport = true }: {
  students: Student[];
  onToast: (message: string) => void;
  // False for the office counter: the audit stays on screen and on paper, never a file.
  canExport?: boolean;
}) {
  const [followUps, setFollowUps] = useState<FeeFollowUp[]>([]);
  const [payments, setPayments] = useState<FeePayment[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [reloadToken, setReloadToken] = useState(0);

  const today = todayKey();

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      setLoading(true);
      const since = new Date(Date.now() - DAYS * 24 * 60 * 60 * 1000).toISOString();
      const [log, pay] = await Promise.all([fetchFollowUpsSince(since), fetchFeePayments(600)]);
      if (cancelled) return;
      setFollowUps(log.entries);
      setPayments(pay.payments);
      setError(log.error ?? pay.error);
      setLoading(false);
    })();
    return () => { cancelled = true; };
  }, [reloadToken]);

  const reload = useCallback(() => setReloadToken((token) => token + 1), []);

  const summary = useMemo(
    () => buildRecoverySummary(
      students
        .filter((student) => student.status === 'active' && Number(student.fee_balance ?? 0) > 0)
        .map((student) => ({
          id: student.id,
          full_name: student.full_name,
          class_name: student.class_name,
          section_name: student.section_name,
          fee_balance: Number(student.fee_balance ?? 0),
        })),
      followUps,
      payments,
      today,
      HIGH_DUE_FLOOR,
    ),
    [students, followUps, payments, today],
  );

  const promises = useMemo(
    () => followUps
      .filter((entry) => entry.outcome === 'promised' && entry.promised_date && entry.promised_date <= today)
      .sort((a, b) => (a.promised_date ?? '').localeCompare(b.promised_date ?? '')),
    [followUps, today],
  );

  const exportAudit = () => {
    const rows: (string | number | null)[][] = [
      ['Fee Recovery & Call Audit', `Last ${DAYS} days`, `Generated ${stamp(new Date().toISOString())}`],
      [],
      ['High-dues students', summary.highDues.count, formatMoney(summary.highDues.total)],
      ['Calls logged today', summary.callsToday],
      ['Promises due today', summary.promisesDue],
      ['Promises overdue', summary.promisesOverdue],
      ['Never contacted', summary.neverContacted],
      ['Recovered after follow-up', formatMoney(summary.recoveredFromContacted)],
      [],
      ['Student', 'Class', 'Due', 'Calls logged', 'Last contact', 'Last outcome', 'Recovered since first call'],
      ...summary.rows.map((row) => [
        row.studentName,
        `${row.className} · ${row.sectionName}`,
        row.due,
        row.calls,
        row.lastFollowUp ? row.lastFollowUp.logged_at : 'Never',
        row.lastFollowUp ? outcomeShortLabel(row.lastFollowUp.outcome) : 'Never contacted',
        row.recovered,
      ]),
    ];
    downloadCsv('fee-recovery-call-audit.csv', toCsv(rows));
    onToast('The recovery audit was exported.');
  };

  return (
    <div className="fee-section fu-audit">
      <section className="fee-card">
        <div className="fee-card-head">
          <div>
            <span className="eyebrow">Administrator audit</span>
            <h2>Fee Recovery &amp; Call Audit</h2>
            <p className="fu-audit-intro">Follow-up calls logged by the office in the last {DAYS} days, the promises they produced, and the money that came in afterwards.</p>
          </div>
          <div className="fee-quick">
            {canExport && <button className="secondary-button" onClick={exportAudit}><Download size={15} /> Export audit</button>}
            <button className="secondary-button" onClick={reload} disabled={loading}><RefreshCw size={15} /> Refresh</button>
          </div>
        </div>

        {error && <p className="dmc-warning">{error}</p>}

        {loading ? (
          <p className="empty-state"><Loader2 size={16} className="auth-spinner" /> Building the audit…</p>
        ) : (
          <div className="fu-audit-kpis">
            <div className="fu-audit-kpi coral">
              <BellRing size={18} />
              <div><span>High-dues students</span><strong>{summary.highDues.count}</strong><small>{<Money value={formatMoney(summary.highDues.total)} />} outstanding · over {<Money value={formatMoney(HIGH_DUE_FLOOR)} />}</small></div>
            </div>
            <div className="fu-audit-kpi sky">
              <PhoneCall size={18} />
              <div><span>Calls logged today</span><strong>{summary.callsToday}</strong><small>Across every class</small></div>
            </div>
            <div className="fu-audit-kpi sun">
              <CalendarClock size={18} />
              <div><span>Promises due today</span><strong>{summary.promisesDue}</strong><small>{summary.promisesOverdue} already overdue</small></div>
            </div>
            <div className="fu-audit-kpi rose">
              <UserX size={18} />
              <div><span>Never contacted</span><strong>{summary.neverContacted}</strong><small>Defaulters with no call logged</small></div>
            </div>
            <div className="fu-audit-kpi mint">
              <TrendingUp size={18} />
              <div><span>Recovered after follow-up</span><strong>{<Money value={formatMoney(summary.recoveredFromContacted)} />}</strong><small>Paid on or after the first call</small></div>
            </div>
          </div>
        )}
      </section>

      {!loading && promises.length > 0 && (
        <section className="fee-card">
          <div className="fee-card-head">
            <div><span className="eyebrow">Promises</span><h2>Promised dates reached or passed</h2></div>
            <span className="fee-hint">{promises.length} to check</span>
          </div>
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>Student</th>
                  <th>Class</th>
                  <th>Promised on</th>
                  <th>Logged by</th>
                  <th className="text-right">Due now</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {promises.map((entry) => {
                  const overdue = (entry.promised_date ?? '') < today;
                  return (
                    <tr key={entry.id}>
                      <td><strong>{entry.student_name}</strong></td>
                      <td>{entry.class_name} · {entry.section_name}</td>
                      <td>{entry.promised_date ? new Date(`${entry.promised_date}T00:00:00`).toLocaleDateString(undefined, { dateStyle: 'medium' }) : '—'}</td>
                      <td>{entry.logged_by_name || 'School staff'}<small className="fee-sub">{stamp(entry.logged_at)}</small></td>
                      <td className="text-right tabular-nums">{<Money value={formatMoney(Number(entry.due_amount ?? 0))} />}</td>
                      <td>
                        <span className={`fu-badge ${overdue ? 'overdue' : 'logged'}`}>
                          <AlertTriangle size={12} /> {overdue ? 'Promise Overdue' : 'Due today'}
                        </span>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </section>
      )}

      {!loading && (
        <section className="fee-card">
          <div className="fee-card-head">
            <div><span className="eyebrow">Recovery</span><h2>Every defaulter and their call history</h2></div>
            <span className="fee-hint">{summary.rows.length} students owing</span>
          </div>
          {summary.rows.length === 0 ? (
            <p className="fee-empty">No student currently owes a fee. Nothing to recover.</p>
          ) : (
            <div className="table-wrap">
              <table>
                <thead>
                  <tr>
                    <th>Student</th>
                    <th>Class</th>
                    <th className="text-right">Due now</th>
                    <th>Calls</th>
                    <th>Last contact</th>
                    <th className="text-right">Recovered since first call</th>
                  </tr>
                </thead>
                <tbody>
                  {summary.rows.map((row) => (
                    <tr key={row.studentId}>
                      <td><strong>{row.studentName}</strong></td>
                      <td>{row.className} · {row.sectionName}</td>
                      <td className="text-right font-semibold tabular-nums text-rose-600">{<Money value={formatMoney(row.due)} />}</td>
                      <td>{row.calls === 0 ? <span className="fu-badge never">Never Contacted</span> : row.calls}</td>
                      <td>
                        {row.lastFollowUp ? (
                          <>{outcomeShortLabel(row.lastFollowUp.outcome)}<small className="fee-sub">{stamp(row.lastFollowUp.logged_at)} · {row.lastFollowUp.logged_by_name}</small></>
                        ) : '—'}
                      </td>
                      <td className="text-right tabular-nums">{row.recovered > 0 ? formatMoney(row.recovered) : '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      )}
    </div>
  );
}
