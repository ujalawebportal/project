import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  Check, ClipboardList, Loader as Loader2, MessageSquareWarning, Printer, Star, TriangleAlert, X,
} from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useClassSections } from '@/lib/classSections';
import { useSchoolData } from '@/lib/schoolData';
import { SchoolLogo } from '@/components/SchoolLogo';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { supabase } from '@/lib/supabase';
import {
  OUTCOME_LABELS, fetchCopyInspections, saveCopyInspection, todayKey,
  type CopyAudit, type CopyInspection,
} from '@/lib/teacherDiary';

const money = (value: number) => `Rs ${Math.round(Number(value) || 0).toLocaleString()}`;

type TeacherOption = { id: string; full_name: string };

const CHECK_ITEMS = [
  { key: 'checkRegularSign', label: 'Regular Teacher Checking & Sign' },
  { key: 'checkMistakesCorrected', label: 'Mistakes Corrected Properly' },
  { key: 'checkIndexDates', label: 'Index & Dates Maintained' },
  { key: 'checkNeatness', label: 'Neatness & Cover' },
] as const;

type CheckKey = typeof CHECK_ITEMS[number]['key'];

const emptyDraft = () => ({
  inspectionDate: todayKey(),
  className: '',
  sectionName: '',
  subject: '',
  teacherId: '',
  teacherName: '',
  studentsChecked: '',
  checkRegularSign: false,
  checkMistakesCorrected: false,
  checkIndexDates: false,
  checkNeatness: false,
  outcome: 'praise' as CopyAudit['outcome'],
  stars: 3,
  fineOn: false,
  fineAmount: 0,
  notifyParent: false,
  remarks: '',
});

// General Copy Inspection: the office inspects any class's notebooks anytime — independent
// of the daily diary — with a checklist, an outcome that feeds the performance board and
// payroll, and an optional parent notification about copy neatness.
export function CopyInspectionTab({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { classes, sectionsFor } = useClassSections();
  const { students } = useSchoolData();

  const [inspections, setInspections] = useState<CopyInspection[]>([]);
  const [teachers, setTeachers] = useState<TeacherOption[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [draft, setDraft] = useState(emptyDraft);
  const [checkedStudents, setCheckedStudents] = useState<string[]>([]);
  const [printing, setPrinting] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    const [{ inspections: rows, error: rowsError }, teachersResult] = await Promise.all([
      fetchCopyInspections(),
      supabase.from('user_profiles').select('id, full_name').eq('role', 'teacher').eq('status', 'active').order('full_name'),
    ]);
    setInspections(rows);
    setTeachers((teachersResult.data ?? []) as TeacherOption[]);
    setError(rowsError);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  const sectionOptions = draft.className ? sectionsFor(draft.className) : [];
  const classStudents = useMemo(
    () => students.filter((student) => student.status === 'active'
      && (!draft.className || student.class_name === draft.className)
      && (!draft.sectionName || student.section_name === draft.sectionName)),
    [students, draft.className, draft.sectionName],
  );

  const set = <K extends keyof ReturnType<typeof emptyDraft>>(key: K, value: ReturnType<typeof emptyDraft>[K]) =>
    setDraft((current) => ({ ...current, [key]: value }));

  const toggleStudent = (id: string) =>
    setCheckedStudents((current) => (current.includes(id) ? current.filter((item) => item !== id) : [...current, id]));

  const save = async () => {
    if (!draft.className) { onToast('Choose the class you inspected.'); return; }
    if (!draft.subject.trim()) { onToast('Enter the subject.'); return; }
    if (!draft.teacherId) { onToast('Choose the assigned teacher.'); return }
    if (draft.outcome === 'fine' && (!draft.fineOn || draft.fineAmount <= 0)) {
      onToast('Turn the fine on and enter an amount in Rs.'); return;
    }
    const teacher = teachers.find((option) => option.id === draft.teacherId);
    setSaving(true);
    const { error: saveError } = await saveCopyInspection({
      ...draft,
      teacherName: teacher?.full_name ?? '',
      studentsChecked: checkedStudents
        .map((id) => classStudents.find((student) => student.id === id)?.full_name ?? '')
        .filter(Boolean)
        .join(', '),
      fineAmount: draft.fineOn ? draft.fineAmount : 0,
    });
    if (saveError) { setSaving(false); onToast(saveError); return; }

    // Optional parent nudge about copy neatness, written per checked student.
    let notified = 0;
    if (draft.notifyParent && checkedStudents.length > 0) {
      const teacherName = teacher?.full_name ?? 'the teacher';
      const rows = checkedStudents.map((id) => {
        const student = classStudents.find((entry) => entry.id === id);
        return {
          student_id: id,
          notification_type: 'copy_inspection',
          title: 'Copy Inspection',
          body: `A copy inspection was carried out for ${draft.className}${draft.sectionName ? ` · ${draft.sectionName}` : ''} (${draft.subject}). Outcome: ${OUTCOME_LABELS[draft.outcome]}. Please make sure the notebook is complete, corrected and neatly maintained. — ${teacherName}`,
        };
      });
      const { data } = await supabase.from('school_portal_notifications').insert(rows).select('id');
      notified = data?.length ?? 0;
    }

    setSaving(false);
    setDraft(emptyDraft());
    setCheckedStudents([]);
    onToast(`Inspection recorded for ${draft.className}${draft.sectionName ? ` · ${draft.sectionName}` : ''}.${notified > 0 ? ` ${notified} parent${notified === 1 ? '' : 's'} notified.` : ''}`);
    void load();
  };

  const printContent = useMemo(() => (
    <div className="print-sheet">
      <div className="print-sheet-header">
        <SchoolLogo alt="SchoolDesk" />
        <div>
          <h1>{SCHOOL_NAME}</h1>
          <p>General Copy Inspection Report</p>
        </div>
      </div>
      <div className="print-sheet-meta">
        <div><strong>Report date:</strong> {todayKey()}</div>
        <div><strong>Inspections listed:</strong> {inspections.length}</div>
      </div>

      <table className="print-sheet-table">
        <thead>
          <tr><th>Date</th><th>Class</th><th>Subject</th><th>Teacher</th><th>Sample copies</th><th>Checklist</th><th>Outcome</th></tr>
        </thead>
        <tbody>
          {inspections.map((row) => (
            <tr key={row.id}>
              <td>{row.inspection_date}</td>
              <td>{row.class_name}{row.section_name ? ` · ${row.section_name}` : ''}</td>
              <td>{row.subject}</td>
              <td>{row.teacher_name}</td>
              <td>{row.students_checked || '—'}</td>
              <td>
                {[
                  row.check_regular_sign && 'Sign',
                  row.check_mistakes_corrected && 'Corrections',
                  row.check_index_dates && 'Index/Dates',
                  row.check_neatness && 'Neatness',
                ].filter(Boolean).join(', ') || '—'}
              </td>
              <td>
                {row.outcome === 'praise'
                  ? `${row.stars} star${row.stars === 1 ? '' : 's'}`
                  : row.outcome === 'warning'
                    ? 'Warning'
                    : `Fine ${money(row.fine_amount ?? 0)}`}
                {row.notify_parent ? ' · parents notified' : ''}
              </td>
            </tr>
          ))}
        </tbody>
      </table>

      <div className="print-sheet-signatures">
        <div>Inspected by (Office)</div>
        <div>Principal</div>
      </div>
    </div>
  ), [inspections]);

  const printSheet = usePrintSheet(printing, printContent);

  const toggleCheck = (key: CheckKey) => set(key, !draft[key]);

  return (
    <div>
      {printSheet}
      <section className="panel diary-entry-panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow"><ClipboardList size={14} /> General copy inspection</span>
            <h2>Inspect any class, anytime</h2>
            <p className="panel-subtitle">Independent of the daily diary — check notebooks, tick the checklist and record the outcome.</p>
          </div>
          <button className="secondary-button" onClick={() => { setPrinting(true); window.setTimeout(() => { window.print(); setPrinting(false); }, 150); }}>
            <Printer size={16} /> Print Inspection Report (A4)
          </button>
        </div>

        <div className="diary-entry-form">
          <label className="control-field">Date
            <input type="date" value={draft.inspectionDate} onChange={(event) => set('inspectionDate', event.target.value)} />
          </label>
          <label className="control-field">Class
            <select value={draft.className} onChange={(event) => { set('className', event.target.value); set('sectionName', ''); setCheckedStudents([]); }}>
              <option value="">Choose class…</option>
              {classes.map((option) => <option key={option} value={option}>{option}</option>)}
            </select>
          </label>
          <label className="control-field">Section
            <select value={draft.sectionName} onChange={(event) => { set('sectionName', event.target.value); setCheckedStudents([]); }}>
              <option value="">All sections</option>
              {sectionOptions.map((option) => <option key={option} value={option}>{option}</option>)}
            </select>
          </label>
          <label className="control-field">Subject
            <input value={draft.subject} onChange={(event) => set('subject', event.target.value)} placeholder="e.g. Mathematics" />
          </label>
          <label className="control-field">Assigned teacher
            <select value={draft.teacherId} onChange={(event) => set('teacherId', event.target.value)}>
              <option value="">Choose teacher…</option>
              {teachers.map((option) => <option key={option.id} value={option.id}>{option.full_name}</option>)}
            </select>
          </label>
        </div>

        <div className="diary-check-grid">
          {CHECK_ITEMS.map((item) => (
            <button
              key={item.key}
              type="button"
              className={`diary-check-toggle${draft[item.key] ? ' on' : ''}`}
              onClick={() => toggleCheck(item.key)}
            >
              <span className="diary-check-box">{draft[item.key] && <Check size={13} />}</span>
              {item.label}
            </button>
          ))}
        </div>

        <div className="diary-sample-block">
          <p className="muted">Sample student(s) checked ({checkedStudents.length} picked from {classStudents.length}):</p>
          <div className="diary-check-grid">
            {classStudents.slice(0, 24).map((student) => (
              <button
                key={student.id}
                type="button"
                className={`diary-check-toggle${checkedStudents.includes(student.id) ? ' on' : ''}`}
                onClick={() => toggleStudent(student.id)}
              >
                <span className="diary-check-box">{checkedStudents.includes(student.id) && <Check size={13} />}</span>
                {student.full_name}
              </button>
            ))}
          </div>
          {classStudents.length === 0 && <p className="muted">Choose a class to see its students.</p>}
        </div>

        <div className="diary-entry-form">
          <label className="control-field">Outcome
            <select value={draft.outcome} onChange={(event) => set('outcome', event.target.value as CopyAudit['outcome'])}>
              <option value="praise">{OUTCOME_LABELS.praise}</option>
              <option value="warning">{OUTCOME_LABELS.warning}</option>
              <option value="fine">{OUTCOME_LABELS.fine}</option>
            </select>
          </label>
          {draft.outcome === 'praise' && (
            <label className="control-field">Gold stars
              <select value={draft.stars} onChange={(event) => set('stars', Number(event.target.value))}>
                {[1, 2, 3, 4, 5].map((count) => <option key={count} value={count}>{'⭐'.repeat(count)} ({count})</option>)}
              </select>
            </label>
          )}
          {draft.outcome === 'fine' && (
            <>
              <label className="control-field diary-fine-toggle">Deduct from payroll
                <button
                  type="button"
                  role="switch"
                  aria-checked={draft.fineOn}
                  className={`diary-toggle${draft.fineOn ? ' on' : ''}`}
                  onClick={() => set('fineOn', !draft.fineOn)}
                >
                  <span>{draft.fineOn ? 'ON' : 'OFF'}</span>
                </button>
              </label>
              {draft.fineOn && (
                <label className="control-field">Fine amount (Rs)
                  <input type="number" min="1" value={draft.fineAmount || ''} onChange={(event) => set('fineAmount', Number(event.target.value) || 0)} placeholder="e.g. 200" />
                </label>
              )}
            </>
          )}
          <label className="control-field diary-fine-toggle">Notify parent about copy neatness
            <button
              type="button"
              role="switch"
              aria-checked={draft.notifyParent}
              className={`diary-toggle${draft.notifyParent ? ' on' : ''}`}
              onClick={() => set('notifyParent', !draft.notifyParent)}
            >
              <span>{draft.notifyParent ? 'ON' : 'OFF'}</span>
            </button>
          </label>
        </div>

        <textarea
          className="diary-lesson-input"
          rows={2}
          value={draft.remarks}
          onChange={(event) => set('remarks', event.target.value)}
          placeholder="Remarks, e.g. Copies well maintained; two students need to complete back-work…"
        />

        {draft.outcome === 'fine' && draft.fineOn && (
          <p className="diary-fine-note"><TriangleAlert size={14} /> This fine will be deducted from the assigned teacher&apos;s monthly salary and listed as a “Diary Audit Fine” on the salary slip.</p>
        )}
        {draft.outcome === 'warning' && (
          <p className="diary-fine-note"><MessageSquareWarning size={14} /> An official warning will be recorded on the teacher&apos;s performance board.</p>
        )}

        <button className="primary-button" onClick={() => void save()} disabled={saving}>
          {saving ? <Loader2 size={16} className="auth-spinner" /> : <Check size={16} />} Record inspection
        </button>
      </section>

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow"><ClipboardList size={14} /> Inspection register</span>
            <h2>Past inspections</h2>
          </div>
        </div>
        {loading && <p className="empty-state"><Loader2 size={16} className="auth-spinner" /> Loading inspections…</p>}
        {error && <p className="dmc-warning">{error}</p>}
        {!loading && !error && inspections.length === 0 && (
          <p className="empty-state large">No inspections recorded yet. Use the form above to record the first one.</p>
        )}
        {!loading && inspections.length > 0 && (
          <div className="table-wrap">
            <table>
              <thead>
                <tr><th>Date</th><th>Class</th><th>Subject</th><th>Teacher</th><th>Sample copies</th><th>Checklist</th><th>Outcome</th></tr>
              </thead>
              <tbody>
                {inspections.map((row) => (
                  <tr key={row.id}>
                    <td>{row.inspection_date}</td>
                    <td>{row.class_name}{row.section_name ? ` · ${row.section_name}` : ''}</td>
                    <td>{row.subject}</td>
                    <td>{row.teacher_name}</td>
                    <td className="diary-lesson-cell">{row.students_checked || '—'}</td>
                    <td className="diary-lesson-cell">
                      {[
                        row.check_regular_sign && 'Sign',
                        row.check_mistakes_corrected && 'Corrections',
                        row.check_index_dates && 'Index/Dates',
                        row.check_neatness && 'Neatness',
                      ].filter(Boolean).join(', ') || '—'}
                    </td>
                    <td>
                      <span className={`diary-audit-badge diary-${row.outcome}`}>
                        {row.outcome === 'praise'
                          ? <><Star size={12} /> {row.stars}</>
                          : row.outcome === 'warning'
                            ? <MessageSquareWarning size={12} /> 
                            : money(row.fine_amount ?? 0)}
                      </span>
                      {row.notify_parent && <small className="muted"> · parents notified</small>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
