import { Loader as Loader2 } from 'lucide-react';
import type { ExamHistoryRow, PreviousSessionSummary } from '@/lib/studentExamHistory';

// The Exams drawer's table, shared by the search-row expansion and the View record
// modal. Styling leans on theme variables so Ujala Espresso, Dark and Light all read
// correctly without per-theme copies.
export function StudentExamHistory({ rows, summary, loading, error }: {
  rows: ExamHistoryRow[];
  summary: PreviousSessionSummary | null;
  loading: boolean;
  error: string | null;
}) {
  if (loading) return <p className="eh-note"><Loader2 className="spin" size={14} /> Loading exam history…</p>;
  if (error) return <p className="eh-note eh-error">{error}</p>;
  return (
    <div className="eh-wrap">
      {summary && (
        <div className="eh-summary">
          <strong>Previous Session Summary — {summary.sessionName}</strong>
          <span>
            Class {summary.fromClass}
            {summary.percentage !== null ? ` · Final overall ${summary.percentage}%` : ''}
            {summary.position ? ` · Position ${summary.position}` : ''}
            {' · '}
            <em className={summary.outcome.startsWith('Conditional') ? 'eh-outcome eh-conditional' : 'eh-outcome'}>{summary.outcome}</em>
          </span>
        </div>
      )}
      {rows.length === 0 ? (
        <p className="eh-note">No exam marks recorded for this student yet.</p>
      ) : (
        <div className="eh-table-wrap">
          <table className="eh-table">
            <thead>
              <tr>
                <th>Session</th>
                <th>Class &amp; Section</th>
                <th>Exam / Term</th>
                <th>Marks (Obtained / Total)</th>
                <th>Percentage &amp; Grade</th>
                <th>Class Position</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => (
                <tr key={row.key}>
                  <td>{row.sessionName}</td>
                  <td>{row.className}{row.className ? '' : '—'}</td>
                  <td>{row.examName}</td>
                  <td className="eh-num">{row.obtained} / {row.total}</td>
                  <td>
                    {row.percentage}% · <span className={`eh-grade eh-grade-${row.grade.replace(/[^A-Za-z]/g, '').toUpperCase()}`}>{row.grade}</span>
                  </td>
                  <td className="eh-num">{row.position}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
