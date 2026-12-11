import { useEffect, useState } from 'react';
import { ClipboardList } from 'lucide-react';
import { formatDay } from '@/lib/fees';
import { fetchPortalBehavior, type PortalBehaviorEntry, type BehaviorType } from '@/lib/behavior';

const TYPE_BADGE: Record<BehaviorType, string> = {
  positive: 'behavior-badge positive',
  minor_warning: 'behavior-badge warning',
  serious_complaint: 'behavior-badge serious',
};

const TYPE_LABEL: Record<BehaviorType, string> = {
  positive: 'Positive',
  minor_warning: 'Minor Warning',
  serious_complaint: 'Serious Complaint',
};

const CATEGORY_LABEL: Record<string, string> = {
  discipline: 'Discipline',
  uniform: 'Uniform / Cleanliness',
  homework: 'Homework',
  behavior: 'Behavior',
};

export function PortalBehaviorPanel({ studentId, studentName }: { studentId: string; studentName: string }) {
  const [entries, setEntries] = useState<PortalBehaviorEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    void (async () => {
      setLoading(true);
      const { entries: list, error: err } = await fetchPortalBehavior(studentId);
      if (!active) return;
      setEntries(list);
      setError(err);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [studentId]);

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Student Welfare</span>
          <h2>Behavior &amp; Remarks</h2>
          <p className="panel-subtitle">Notices and appreciation shared by the school for {studentName}.</p>
        </div>
        <ClipboardList size={20} />
      </div>
      {error && <p className="dmc-warning">{error}</p>}
      <div style={{ padding: '0 20px 20px' }}>
        {loading ? (
          <p className="empty-state">Loading behavior entries…</p>
        ) : entries.length === 0 ? (
          <p className="empty-state">No behavior entries have been shared for this student yet.</p>
        ) : (
          <div className="table-wrap">
            <table>
              <thead><tr><th>Date</th><th>Type</th><th>Category</th><th>Remarks</th><th>Recorded by</th></tr></thead>
              <tbody>
                {entries.map((entry) => (
                  <tr key={entry.id}>
                    <td className="muted-cell">{formatDay(entry.entry_date)}</td>
                    <td><span className={TYPE_BADGE[entry.entry_type]}>{TYPE_LABEL[entry.entry_type]}</span></td>
                    <td>{CATEGORY_LABEL[entry.category] ?? entry.category}</td>
                    <td>{entry.description}</td>
                    <td className="muted-cell">{entry.recorded_by_name ?? '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </section>
  );
}
