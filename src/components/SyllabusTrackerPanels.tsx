import { useEffect, useState } from 'react';
import { BookOpen, Save } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useClassSections } from '@/lib/classSections';
import { scopedClasses, scopedSections, useTeacherScope } from '@/lib/teacherScope';
import { fetchSyllabusProgress, upsertSyllabusProgress, type SyllabusProgress } from '@/lib/syllabusProgress';

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

// The teacher's syllabus update panel. A teacher sees only their own classes and subjects,
// and can update completion % and current topic for each.
export function TeacherSyllabusPanel({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { classes, sectionsFor } = useClassSections();
  const { scope, isTeacher } = useTeacherScope();
  const [progress, setProgress] = useState<SyllabusProgress[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [edits, setEdits] = useState<Record<string, { percentage: number; topic: string }>>({});
  const [savingKey, setSavingKey] = useState<string | null>(null);

  const load = async () => {
    setLoading(true);
    const { items, error: err } = await fetchSyllabusProgress();
    setProgress(items);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const myClasses = isTeacher ? scopedClasses(scope, classes) : classes;

  // Build the list of class/section/subject rows the teacher can edit, using their scope
  // and the existing progress rows. For subjects, we use what's in the progress table
  // plus the teacher's known subjects.
  const rows: { className: string; sectionName: string; subjectName: string; existing: SyllabusProgress | null }[] = [];
  for (const cls of myClasses) {
    const sections = isTeacher ? scopedSections(scope, cls, sectionsFor(cls)) : sectionsFor(cls);
    for (const sec of sections) {
      // Subjects for this class+section from progress table
      const existingSubjects = progress.filter((p) => p.class_name === cls && (p.section_name ?? '') === sec);
      for (const p of existingSubjects) {
        rows.push({ className: cls, sectionName: sec, subjectName: p.subject_name, existing: p });
      }
      // Also include teacher's assigned subjects for this class+section if not already listed
      if (isTeacher) {
        for (const subj of scope.subjects) {
          if (!rows.some((r) => r.className === cls && r.sectionName === sec && r.subjectName === subj)) {
            rows.push({ className: cls, sectionName: sec, subjectName: subj, existing: null });
          }
        }
      }
    }
  }

  const editKey = (r: { className: string; sectionName: string; subjectName: string }) =>
    `${r.className}|||${r.sectionName}|||${r.subjectName}`;

  const getEdit = (key: string, existing: SyllabusProgress | null) => {
    if (edits[key]) return edits[key];
    return { percentage: existing?.completion_percentage ?? 0, topic: existing?.current_topic ?? '' };
  };

  const setEdit = (key: string, field: 'percentage' | 'topic', value: string | number) => {
    setEdits((prev) => ({
      ...prev,
      [key]: { ...getEdit(key, null), ...prev[key], [field]: value },
    }));
  };

  const handleSave = async (row: { className: string; sectionName: string; subjectName: string }) => {
    const key = editKey(row);
    const edit = getEdit(key, null);
    if (edit.percentage < 0 || edit.percentage > 100) { onToast('Completion must be between 0 and 100.'); return; }
    setSavingKey(key);
    const { error } = await upsertSyllabusProgress({
      class_name: row.className,
      section_name: row.sectionName,
      subject_name: row.subjectName,
      completion_percentage: edit.percentage,
      current_topic: edit.topic.trim() || null,
      updated_by: profile?.id ?? null,
      updated_by_name: profile?.full_name ?? null,
    });
    setSavingKey(null);
    if (error) { onToast(error); return; }
    onToast('Syllabus progress saved.');
    setEdits((prev) => { const next = { ...prev }; delete next[key]; return next; });
    void load();
  };

  if (loading) return <section className="panel"><p className="empty-state">Loading syllabus progress…</p></section>;
  if (error) return <section className="panel"><p className="dmc-warning">{error}</p></section>;

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Syllabus Completion Tracker</span>
          <h2>Update your syllabus progress</h2>
          <p className="panel-subtitle">Set the completion percentage and current chapter for each of your assigned class and subject.</p>
        </div>
        <BookOpen size={20} />
      </div>
      <div style={{ padding: '0 20px 20px' }}>
        {rows.length === 0 ? (
          <p className="empty-state">No subjects are assigned to you yet. Ask the administrator to assign your classes and subjects.</p>
        ) : (
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>Class</th>
                  <th>Section</th>
                  <th>Subject</th>
                  <th style={{ width: '140px' }}>Completion %</th>
                  <th>Current topic</th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                {rows.map((row) => {
                  const key = editKey(row);
                  const edit = getEdit(key, row.existing);
                  return (
                    <tr key={key}>
                      <td>{row.className}</td>
                      <td>{row.sectionName}</td>
                      <td>{row.subjectName}</td>
                      <td>
                        <input
                          type="number"
                          min={0}
                          max={100}
                          value={edit.percentage}
                          onChange={(e) => setEdit(key, 'percentage', Math.max(0, Math.min(100, Number(e.target.value) || 0)))}
                          style={{ width: '70px' }}
                        />
                      </td>
                      <td>
                        <input
                          type="text"
                          value={edit.topic}
                          onChange={(e) => setEdit(key, 'topic', e.target.value)}
                          placeholder="e.g. Chapter 5 — Algebra"
                          maxLength={200}
                        />
                      </td>
                      <td>
                        <button
                          type="button"
                          className="secondary-button"
                          style={{ padding: '6px 10px', fontSize: '0.8125rem' }}
                          disabled={savingKey === key}
                          onClick={() => void handleSave(row)}
                        >
                          <Save size={13} /> {savingKey === key ? '…' : 'Save'}
                        </button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </section>
  );
}

// The admin's class-wise syllabus overview. Read-only, showing progress across all classes.
export function AdminSyllabusOverview({ onToast }: { onToast: (message: string) => void }) {
  const [progress, setProgress] = useState<SyllabusProgress[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    void (async () => {
      const { items, error: err } = await fetchSyllabusProgress();
      setProgress(items);
      setError(err);
      setLoading(false);
    })();
  }, []);

  if (loading) return <section className="panel"><p className="empty-state">Loading syllabus overview…</p></section>;
  if (error) return <section className="panel"><p className="dmc-warning">{error}</p></section>;

  // Group by class
  const byClass = new Map<string, SyllabusProgress[]>();
  for (const item of progress) {
    const list = byClass.get(item.class_name) ?? [];
    list.push(item);
    byClass.set(item.class_name, list);
  }
  const sortedClasses = Array.from(byClass.keys()).sort();

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Class-wise syllabus progress</span>
          <h2>Syllabus Completion Overview</h2>
          <p className="panel-subtitle">See how far each class has progressed through their subjects.</p>
        </div>
        <BookOpen size={20} />
      </div>
      <div style={{ padding: '0 20px 20px' }}>
        {sortedClasses.length === 0 ? (
          <p className="empty-state">No syllabus progress has been recorded yet. Teachers can update it from their dashboard.</p>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
            {sortedClasses.map((cls) => {
              const items = byClass.get(cls)!;
              const avg = Math.round(items.reduce((s, i) => s + i.completion_percentage, 0) / items.length);
              return (
                <div key={cls} style={{ border: '1px solid var(--border-color)', borderRadius: '12px', padding: '14px' }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '10px' }}>
                    <strong>{cls}</strong>
                    <span className="status-pill">{avg}% average</span>
                  </div>
                  <div className="table-wrap">
                    <table>
                      <thead><tr><th>Section</th><th>Subject</th><th>Completion</th><th>Current topic</th><th>Updated by</th><th>Updated</th></tr></thead>
                      <tbody>
                        {items.map((item) => (
                          <tr key={item.id}>
                            <td>{item.section_name || '—'}</td>
                            <td>{item.subject_name}</td>
                            <td>
                              <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                                <div style={{ width: '80px', height: '6px', borderRadius: '3px', background: 'var(--surface-2)', overflow: 'hidden' }}>
                                  <div style={{ width: `${item.completion_percentage}%`, height: '100%', background: 'var(--accent-color, #3b82f6)' }} />
                                </div>
                                <span>{item.completion_percentage}%</span>
                              </div>
                            </td>
                            <td>{item.current_topic || '—'}</td>
                            <td className="muted-cell">{item.updated_by_name || '—'}</td>
                            <td className="muted-cell">{new Date(item.updated_at).toLocaleDateString()}</td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </section>
  );
}
