import { useEffect, useMemo, useState } from 'react';
import { AlertCircle, CalendarDays, ClipboardList, GraduationCap, Lock } from 'lucide-react';
import { formatDisplayDate } from '@/lib/classOffDays';
import { fetchPortalExams, type PortalExamsPayload } from '@/lib/portalData';

// The results side of the portal. The date sheet is always visible — a family needs it to
// know when an exam is — but the report card itself is held back while a fee balance is
// outstanding, and the reason is stated plainly rather than the screen looking broken.
export function PortalExamsPanel({ studentId, studentName, className }: { studentId: string; studentName: string; className: string }) {
  const [payload, setPayload] = useState<PortalExamsPayload | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [examFilter, setExamFilter] = useState('');

  useEffect(() => {
    let active = true;
    setLoading(true);
    void (async () => {
      const result = await fetchPortalExams(studentId);
      if (!active) return;
      setPayload(result.payload);
      setError(result.error);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [studentId]);

  const cycles = payload?.exams ?? [];
  const datesheet = useMemo(() => {
    const rows = payload?.datesheet ?? [];
    return examFilter ? rows.filter((row) => row.exam_type_id === examFilter) : rows;
  }, [payload, examFilter]);

  const marks = useMemo(() => {
    const rows = payload?.results ?? [];
    return examFilter ? rows.filter((row) => row.exam_type_id === examFilter) : rows;
  }, [payload, examFilter]);

  // The exam cycle a mark belongs to, so a list spanning two exams still reads clearly.
  const cycleName = (id: string) => cycles.find((cycle) => cycle.id === id)?.name ?? 'Exam';

  const totals = useMemo(() => {
    const obtained = marks.reduce((sum, mark) => sum + (mark.is_absent ? 0 : Number(mark.obtained_marks ?? 0)), 0);
    const max = marks.reduce((sum, mark) => sum + Number(mark.max_marks ?? 0), 0);
    const failed = marks.filter((mark) => {
      if (mark.is_absent) return true;
      if (mark.pass_marks == null || mark.obtained_marks == null) return false;
      return Number(mark.obtained_marks) < Number(mark.pass_marks);
    }).length;
    return { obtained, max, failed, percentage: max > 0 ? Math.round((obtained / max) * 1000) / 10 : 0 };
  }, [marks]);

  const blocked = Boolean(payload?.blocked);

  return (
    <div className="portal-stack">
      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow">Examinations</span>
            <h2>{studentName}'s exams &amp; results</h2>
            <p className="panel-subtitle">
              The date sheet published by the school for {className}, and the report card once the results are out.
            </p>
          </div>
          <ClipboardList size={20} />
        </div>

        {error && <p className="dmc-warning">{error}</p>}

        {loading ? (
          <p className="empty-state">Loading the examination record…</p>
        ) : (
          <>
            {cycles.length > 0 && (
              <div className="fee-filters">
                <label className="control-field">
                  <span>Examination</span>
                  <select value={examFilter} onChange={(event) => setExamFilter(event.target.value)}>
                    <option value="">All examinations</option>
                    {cycles.map((cycle) => <option key={cycle.id} value={cycle.id}>{cycle.name}</option>)}
                  </select>
                </label>
              </div>
            )}

            <h3 className="portal-sub-heading"><CalendarDays size={15} /> Date sheet</h3>
            {datesheet.length === 0 ? (
              <p className="empty-state">No date sheet has been published for {className} yet.</p>
            ) : (
              <div className="table-wrap">
                <table>
                  <thead>
                    <tr><th>Date</th><th>Day</th><th>Subject</th><th>Time</th><th>Room</th></tr>
                  </thead>
                  <tbody>
                    {datesheet.map((row) => (
                      <tr key={row.id}>
                        <td><strong>{formatDisplayDate(row.exam_date)}</strong></td>
                        <td>{row.weekday || new Date(`${row.exam_date}T00:00:00`).toLocaleDateString(undefined, { weekday: 'long' })}</td>
                        <td>{row.subject_name}</td>
                        <td className="fee-mono">{row.start_time || '—'}{row.end_time ? `–${row.end_time}` : ''}</td>
                        <td>{row.room_number || '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </>
        )}
      </section>

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow">Report card</span>
            <h2>Result</h2>
          </div>
          <GraduationCap size={20} />
        </div>

        {loading ? (
          <p className="empty-state">Loading the result…</p>
        ) : blocked ? (
          <div className="portal-results-locked">
            <Lock size={26} />
            <strong>Please clear pending fee dues to view results</strong>
            <p>
              There is an outstanding balance of Rs. {Number(payload?.due_amount ?? 0).toLocaleString()} on this
              account. The report card is released as soon as the dues are cleared at the school office.
            </p>
          </div>
        ) : marks.length === 0 ? (
          <p className="empty-state">No result has been published yet. It appears here once the school releases the marks.</p>
        ) : (
          <>
            <div className="portal-stat-row">
              <div className="portal-stat-card strong">
                <span>Overall</span>
                <strong>{totals.percentage.toFixed(1)}%</strong>
                <small>{totals.obtained} of {totals.max} marks</small>
              </div>
              <div className="portal-stat-card"><span>Subjects</span><strong>{marks.length}</strong></div>
              <div className="portal-stat-card"><span>Not cleared</span><strong>{totals.failed}</strong></div>
            </div>

            <div className="table-wrap">
              <table>
                <thead>
                  <tr><th>Subject</th><th>Examination</th><th className="text-right">Max</th><th className="text-right">Obtained</th><th className="text-right">Pass marks</th><th>Grade</th><th>Result</th></tr>
                </thead>
                <tbody>
                  {marks.map((mark) => {
                    const passed = !mark.is_absent && (mark.pass_marks == null || mark.obtained_marks == null
                      ? true
                      : Number(mark.obtained_marks) >= Number(mark.pass_marks));
                    return (
                      <tr key={mark.id}>
                        <td><strong>{mark.subject_name ?? '—'}</strong></td>
                        <td>{cycleName(mark.exam_type_id)}</td>
                        <td className="text-right tabular-nums">{mark.max_marks == null ? '—' : Number(mark.max_marks)}</td>
                        <td className="text-right tabular-nums font-semibold">
                          {mark.is_absent ? 'Absent' : mark.obtained_marks == null ? '—' : Number(mark.obtained_marks)}
                        </td>
                        <td className="text-right tabular-nums">{mark.pass_marks == null ? '—' : Number(mark.pass_marks)}</td>
                        <td>{mark.grade || '—'}</td>
                        <td>
                          <span className={`fee-status ${passed ? 'paid' : 'unpaid'}`}>{passed ? 'Pass' : 'Not cleared'}</span>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </>
        )}
      </section>

      {blocked && (
        <p className="fin-hint"><AlertCircle size={14} /> Results and the homework diary are both released once the outstanding fee is cleared.</p>
      )}
    </div>
  );
}
