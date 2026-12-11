import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  BookOpenCheck, CalendarDays, Check, ClipboardCheck, ClipboardList, FileUp, Loader as Loader2,
  MessageSquareWarning, NotebookPen, Printer, Star, StarHalf, TriangleAlert, X,
} from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { useTeacherScope } from '@/lib/teacherScope';
import { SchoolLogo } from '@/components/SchoolLogo';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { supabase } from '@/lib/supabase';
import {
  COPY_STATUS_LABELS, DIARY_TYPE_LABELS, OUTCOME_LABELS, fetchDiaryAudits, fetchDiaryEntries,
  fetchPerformanceBoard, todayKey, verifyStudentCopy,
  type CopyAudit, type DiaryEntryType, type PerformanceRow, type TeacherDiaryEntry,
} from '@/lib/teacherDiary';
import { CopyInspectionTab } from '@/components/CopyInspectionTab';
import { ExerciseSubmissionsTab } from '@/components/ExerciseSubmissionsTab';

const money = (value: number) => `Rs ${Math.round(Number(value) || 0).toLocaleString()}`;

const TYPE_TONES: Record<DiaryEntryType, string> = {
  classwork: 'status-pill',
  homework: 'status-pill diary-pill-homework',
  test: 'status-pill diary-pill-test',
};

const PERIODS = [1, 2, 3, 4, 5, 6, 7, 8];

const ENTRY_DATE_TODAY = todayKey();

// The Teacher Diary: teachers log each period's lesson; the office audits the students'
// copies against it, awarding praise stars, warnings and optional salary-linked fines.
export function TeacherDiaryModule({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const { scope, isTeacher } = useTeacherScope();
  const isManager = profile?.role === 'admin' || profile?.role === 'office_assistant';

  const [entries, setEntries] = useState<TeacherDiaryEntry[]>([]);
  const [audits, setAudits] = useState<CopyAudit[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [dateFilter, setDateFilter] = useState('');
  const [teacherFilter, setTeacherFilter] = useState('');
  const [missingTodayOpen, setMissingTodayOpen] = useState(false);
  const [verifyTarget, setVerifyTarget] = useState<TeacherDiaryEntry | null>(null);
  const [printing, setPrinting] = useState(false);
  const [subTab, setSubTab] = useState<'diary' | 'inspection' | 'exercises'>('diary');
  const [boardRows, setBoardRows] = useState<PerformanceRow[]>([]);
  const [boardError, setBoardError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    const { entries: list, error: listError } = await fetchDiaryEntries();
    const { audits: rows, error: auditError } = await fetchDiaryAudits(list.map((entry) => entry.id));
    setEntries(list);
    setAudits(rows);
    setError(listError ?? auditError);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  const loadBoard = useCallback(async () => {
    const { rows, error: boardLoadError } = await fetchPerformanceBoard();
    setBoardRows(rows);
    setBoardError(boardLoadError);
  }, []);

  useEffect(() => { void loadBoard(); }, [loadBoard]);

  const auditsByDiary = useMemo(() => {
    const map = new Map<string, CopyAudit[]>();
    for (const row of audits) {
      const list = map.get(row.diary_id) ?? [];
      list.push(row);
      map.set(row.diary_id, list);
    }
    return map;
  }, [audits]);

  const teachers = useMemo(() => {
    const map = new Map<string, string>();
    for (const entry of entries) map.set(entry.created_by, entry.created_by_name);
    return Array.from(map.entries()).sort((a, b) => a[1].localeCompare(b[1]));
  }, [entries]);

  const visible = useMemo(() => {
    return entries.filter((entry) => {
      if (isTeacher && entry.created_by !== profile?.id) return false;
      if (dateFilter && entry.entry_date !== dateFilter) return false;
      if (teacherFilter && entry.created_by !== teacherFilter) return false;
      return true;
    });
  }, [entries, isTeacher, profile?.id, dateFilter, teacherFilter]);

  const auditsById = audits.length;
  const matchedCount = audits.filter((row) => row.copy_status === 'matched').length;

  const printContent = useMemo(() => (
    <div className="print-sheet">
      <div className="print-sheet-header">
        <SchoolLogo alt="SchoolDesk" />
        <div>
          <h1>{SCHOOL_NAME}</h1>
          <p>Teacher Diary &amp; Copy Audit Report</p>
        </div>
      </div>
      <div className="print-sheet-meta">
        <div><strong>Report date:</strong> {todayKey()}</div>
        <div><strong>Entries listed:</strong> {visible.length}</div>
        <div><strong>Copies verified:</strong> {auditsById} (matched {matchedCount})</div>
        <div><strong>Filter:</strong> {[teacherFilter ? teachers.find(([id]) => id === teacherFilter)?.[1] : '', dateFilter].filter(Boolean).join(' · ') || 'All entries'}</div>
      </div>

      <h2 className="print-sheet-h2">Diary entries &amp; verifications</h2>
      <table className="print-sheet-table">
        <thead><tr><th>Date</th><th>Period</th><th>Class</th><th>Subject</th><th>Type</th><th>Teacher</th><th>Lesson</th><th>Verifications</th></tr></thead>
        <tbody>
          {visible.map((entry) => {
            const rows = auditsByDiary.get(entry.id) ?? [];
            return (
              <tr key={entry.id}>
                <td>{entry.entry_date}</td>
                <td>P{entry.period_no}</td>
                <td>{entry.class_name}{entry.section_name ? ` · ${entry.section_name}` : ''}</td>
                <td>{entry.subject}</td>
                <td>{DIARY_TYPE_LABELS[entry.entry_type]}</td>
                <td>{entry.created_by_name}</td>
                <td>{entry.lesson_description}</td>
                <td>
                  {rows.length === 0 ? '—' : rows.map((row) => (
                    <div key={row.id}>
                      {row.student_name}: {COPY_STATUS_LABELS[row.copy_status]}
                      {row.outcome === 'praise' ? ` · ${row.stars} star${row.stars === 1 ? '' : 's'}` : ''}
                      {row.outcome === 'warning' ? ' · Warning' : ''}
                      {row.fined ? ` · Fine ${money(row.fine_amount ?? 0)}` : ''}
                    </div>
                  ))}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>

      <h2 className="print-sheet-h2">Teacher performance summary</h2>
      <table className="print-sheet-table">
        <thead><tr><th>Teacher</th><th>Gold Stars</th><th>Praise notes</th><th>Warnings</th><th>Fines applied</th><th>Fine total</th></tr></thead>
        <tbody>
          {boardRows.map((row) => (
            <tr key={row.staffUserId || row.staffName}>
              <td>{row.staffName}</td>
              <td>{row.stars}</td>
              <td>{row.praises}</td>
              <td>{row.warnings}</td>
              <td>{row.fines}</td>
              <td>{money(row.fineTotal)}</td>
            </tr>
          ))}
        </tbody>
      </table>

      <div className="print-sheet-signatures">
        <div>Checked by (Office Assistant)</div>
        <div>Principal</div>
      </div>
    </div>
  ), [visible, auditsByDiary, auditsById, matchedCount, boardRows, teacherFilter, teachers, dateFilter]);

  const printSheet = usePrintSheet(printing, printContent);

  const missingTodayList = useMemo(() => {
    if (!missingTodayOpen) return [];
    const logged = new Set(
      entries.filter((entry) => entry.entry_date === ENTRY_DATE_TODAY).map((entry) => entry.created_by),
    );
    return teachers.filter(([id]) => !logged.has(id));
  }, [missingTodayOpen, entries, teachers]);

  return (
    <div className="page module-page">
      {printSheet}
      <div className="module-heading">
        <div>
          <span className="eyebrow">Teacher Diary & Copy Audit</span>
          <h1>{isManager ? 'Diary & Copy Audit' : 'My Teaching Diary'}</h1>
          <p>
            {isManager
              ? 'Review every teacher\'s daily diary, verify students\' copies and record praise, warnings or fines.'
              : 'Log each period\'s classwork, homework or test. The office checks students\' copies against your diary.'}
          </p>
        </div>
        {isManager && subTab === 'diary' && (
          <button className="secondary-button" onClick={() => { setPrinting(true); window.setTimeout(() => { window.print(); setPrinting(false); }, 150); }}>
            <Printer size={16} /> Print Audit Report (A4)
          </button>
        )}
      </div>

      {(isManager || isTeacher) && (
        <div className="att-tabs" role="tablist">
          <button type="button" role="tab" aria-selected={subTab === 'diary'} className={`att-tab ${subTab === 'diary' ? 'active' : ''}`} onClick={() => setSubTab('diary')}>
            <NotebookPen size={15} /> {isManager ? 'Daily Diary & Audit' : 'My Diary'}
          </button>
          {isManager && (
            <button type="button" role="tab" aria-selected={subTab === 'inspection'} className={`att-tab ${subTab === 'inspection' ? 'active' : ''}`} onClick={() => setSubTab('inspection')}>
              <ClipboardList size={15} /> General Copy Inspection
            </button>
          )}
          <button type="button" role="tab" aria-selected={subTab === 'exercises'} className={`att-tab ${subTab === 'exercises' ? 'active' : ''}`} onClick={() => setSubTab('exercises')}>
            <FileUp size={15} /> Pre-Term Exercises
          </button>
        </div>
      )}

      {isManager && subTab === 'inspection' && <CopyInspectionTab onToast={onToast} />}

      {(isManager || isTeacher) && subTab === 'exercises' && <ExerciseSubmissionsTab onToast={onToast} />}

      {(!isManager || subTab === 'diary') && (<>
      {!isTeacher && <PerformanceBoard rows={boardRows} error={boardError} />}

      {isTeacher && (
        <TeacherEntryForm
          scope={scope}
          teacherName={profile?.full_name ?? ''}
          onSaved={(message) => { onToast(message); void load(); }}
        />
      )}

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow"><NotebookPen size={14} /> Diary register</span>
            <h2>{isManager ? 'All diary entries' : 'My entries'}</h2>
          </div>
          <div className="diary-filters">
            {isManager && (
              <label className="control-field">Teacher
                <select value={teacherFilter} onChange={(event) => setTeacherFilter(event.target.value)}>
                  <option value="">All teachers</option>
                  {teachers.map(([id, name]) => <option key={id} value={id}>{name}</option>)}
                </select>
              </label>
            )}
            <label className="control-field">Date
              <input type="date" value={dateFilter} onChange={(event) => setDateFilter(event.target.value)} />
            </label>
            {dateFilter && <button className="secondary-button" onClick={() => setDateFilter('')}><X size={14} /> Clear</button>}
          </div>
        </div>

        {isManager && (
          <div className="diary-missing-row">
            <button
              type="button"
              className={`secondary-button${missingTodayOpen ? ' diary-missing-active' : ''}`}
              onClick={() => setMissingTodayOpen((current) => !current)}
            >
              <TriangleAlert size={15} /> Missing Diaries Today
            </button>
            {missingTodayOpen && (
              <div className="diary-missing-list">
                {missingTodayList.length === 0
                  ? <span className="status-pill">Every teacher has logged a diary today.</span>
                  : missingTodayList.map(([id, name]) => (
                    <button key={id} type="button" className="status-pill diary-pill-missing" onClick={() => setTeacherFilter(id)}>
                      {name}
                    </button>
                  ))}
              </div>
            )}
          </div>
        )}

        {loading && <p className="empty-state"><Loader2 size={16} className="auth-spinner" /> Loading the diary…</p>}
        {error && <p className="dmc-warning">{error}</p>}
        {!loading && !error && visible.length === 0 && (
          <p className="empty-state large">
            {isManager ? 'No diary entries yet for this filter.' : 'You have not logged a diary entry yet. Use the form above.'}
          </p>
        )}
        {!loading && visible.length > 0 && (
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>Date</th><th>Period</th><th>Class</th><th>Subject</th><th>Type</th>
                  {isManager && <th>Teacher</th>}
                  <th>Lesson</th><th>Copies verified</th>{isManager && <th />}
                </tr>
              </thead>
              <tbody>
                {visible.map((entry) => {
                  const rows = auditsByDiary.get(entry.id) ?? [];
                  return (
                    <tr key={entry.id}>
                      <td>{entry.entry_date}</td>
                      <td>P{entry.period_no}</td>
                      <td>{entry.class_name}{entry.section_name ? ` · ${entry.section_name}` : ''}</td>
                      <td>{entry.subject}</td>
                      <td><span className={TYPE_TONES[entry.entry_type]}>{DIARY_TYPE_LABELS[entry.entry_type]}</span></td>
                      {isManager && <td>{entry.created_by_name}</td>}
                      <td className="diary-lesson-cell">{entry.lesson_description}</td>
                      <td>
                        {rows.length === 0 ? <span className="muted">—</span> : (
                          <span className="diary-audit-badges">
                            {rows.map((row) => (
                              <span key={row.id} className={`diary-audit-badge diary-${row.outcome}`} title={row.remarks}>
                                {row.outcome === 'praise' ? <><Star size={12} /> {row.stars}</> : row.outcome === 'warning' ? <MessageSquareWarning size={12} /> : <>{money(row.fine_amount ?? 0)}</>}
                              </span>
                            ))}
                          </span>
                        )}
                      </td>
                      {isManager && (
                        <td>
                          <button className="row-action-btn diary-verify-btn" title="Verify Student Copy" onClick={() => setVerifyTarget(entry)}>
                            <ClipboardCheck size={15} />
                          </button>
                        </td>
                      )}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {verifyTarget && (
        <VerifyCopyModal
          entry={verifyTarget}
          onClose={() => setVerifyTarget(null)}
          onSaved={() => { setVerifyTarget(null); void load(); }}
          onToast={onToast}
        />
      )}
      </>)}
    </div>
  );
}

export function PerformanceBoard({ rows, error }: { rows: PerformanceRow[]; error?: string | null }) {
  if (error) return <p className="dmc-warning">{error}</p>;
  if (rows.length === 0) return null;
  const leaders = [...rows].sort((a, b) => b.stars - a.stars || a.fineTotal - b.fineTotal);
  return (
    <section className="panel diary-performance-board">
      <div className="panel-header">
        <div>
          <span className="eyebrow"><Star size={14} /> Public Teacher Performance Board</span>
          <h2>Praise stars, warnings & fines</h2>
          <p className="panel-subtitle">Every teacher&apos;s record from the office&apos;s copy audits — the same board for everyone.</p>
        </div>
      </div>
      <div className="table-wrap">
        <table>
          <thead><tr><th>Teacher</th><th>Gold Stars</th><th>Praise notes</th><th>Warnings</th><th>Fines applied</th><th>Fine total</th></tr></thead>
          <tbody>
            {leaders.map((row) => (
              <tr key={row.staffUserId || row.staffName} className={row.staffName === leaders[0]?.staffName && row.stars > 0 ? 'diary-board-leader' : ''}>
                <td>{row.staffName}{row === leaders[0] && row.stars > 0 ? <span className="diary-board-crown">Top of the board</span> : null}</td>
                <td><span className="diary-stars-cell">{'⭐'.repeat(Math.min(row.stars, 5))}{row.stars > 5 ? ` ${row.stars}` : row.stars === 0 ? '—' : ''}</span></td>
                <td>{row.praises}</td>
                <td>{row.warnings > 0 ? <span className="diary-audit-badge diary-warning"><MessageSquareWarning size={12} /> {row.warnings}</span> : '—'}</td>
                <td>{row.fines > 0 ? row.fines : '—'}</td>
                <td>{row.fineTotal > 0 ? money(row.fineTotal) : '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}

type TeacherEntryFormProps = {
  scope: { sections: { class_name: string; section_name: string }[]; classes: string[]; subjects: string[] };
  teacherName: string;
  onSaved: (message: string) => void;
};

function TeacherEntryForm({ scope, teacherName, onSaved }: TeacherEntryFormProps) {
  const [entryDate, setEntryDate] = useState(todayKey());
  const [periodNo, setPeriodNo] = useState('1');
  const [className, setClassName] = useState('');
  const [sectionName, setSectionName] = useState('');
  const [subject, setSubject] = useState('');
  const [entryType, setEntryType] = useState<DiaryEntryType>('classwork');
  const [description, setDescription] = useState('');
  const [saving, setSaving] = useState(false);

  const classOptions = useMemo(() => Array.from(new Set(scope.sections.map((s) => s.class_name))), [scope.sections]);
  const sectionOptions = useMemo(
    () => scope.sections.filter((s) => s.class_name === className).map((s) => s.section_name),
    [scope.sections, className],
  );
  const subjectOptions = useMemo(() => {
    if (scope.subjects.length > 0) return scope.subjects;
    return ['English', 'Urdu', 'Mathematics', 'Science', 'Islamiat', 'Social Studies', 'Computer'];
  }, [scope.subjects]);

  useEffect(() => {
    if (!className && classOptions.length > 0) setClassName(classOptions[0]);
  }, [classOptions, className]);
  useEffect(() => {
    if (sectionOptions.length > 0 && !sectionOptions.includes(sectionName)) setSectionName(sectionOptions[0]);
  }, [sectionOptions, sectionName]);
  useEffect(() => {
    if (!subject && subjectOptions.length > 0) setSubject(subjectOptions[0]);
  }, [subjectOptions, subject]);

  const save = async () => {
    if (!className) { onSaved('Choose the class first.'); return; }
    if (!subject.trim()) { onSaved('Choose the subject.'); return; }
    if (description.trim().length < 3) { onSaved('Write a short lesson description.'); return; }
    setSaving(true);
    const { error } = await supabase.from('school_teacher_diary').insert({
      entry_date: entryDate,
      period_no: Number(periodNo),
      class_name: className,
      section_name: sectionName || null,
      subject: subject.trim(),
      entry_type: entryType,
      lesson_description: description.trim(),
      created_by_name: teacherName,
    });
    setSaving(false);
    if (error) { onSaved('The diary entry could not be saved.'); return; }
    setDescription('');
    onSaved(`Period ${periodNo} diary saved for ${className}${sectionName ? ` · ${sectionName}` : ''}.`);
  };

  return (
    <section className="panel diary-entry-panel">
      <div className="panel-header">
        <div>
          <span className="eyebrow"><BookOpenCheck size={14} /> Daily diary entry</span>
          <h2>Log a period</h2>
        </div>
      </div>
      <div className="diary-entry-form">
        <label className="control-field">Date
          <input type="date" value={entryDate} onChange={(event) => setEntryDate(event.target.value)} />
        </label>
        <label className="control-field">Period
          <select value={periodNo} onChange={(event) => setPeriodNo(event.target.value)}>
            {PERIODS.map((period) => <option key={period} value={period}>Period {period}</option>)}
          </select>
        </label>
        <label className="control-field">Class
          <select value={className} onChange={(event) => setClassName(event.target.value)}>
            {classOptions.length === 0 && <option value="">No class assigned</option>}
            {classOptions.map((option) => <option key={option} value={option}>{option}</option>)}
          </select>
        </label>
        <label className="control-field">Section
          <select value={sectionName} onChange={(event) => setSectionName(event.target.value)}>
            {sectionOptions.map((option) => <option key={option} value={option}>{option}</option>)}
          </select>
        </label>
        <label className="control-field">Subject
          <select value={subject} onChange={(event) => setSubject(event.target.value)}>
            {subjectOptions.map((option) => <option key={option} value={option}>{option}</option>)}
          </select>
        </label>
        <label className="control-field">Type
          <select value={entryType} onChange={(event) => setEntryType(event.target.value as DiaryEntryType)}>
            {(Object.keys(DIARY_TYPE_LABELS) as DiaryEntryType[]).map((option) => (
              <option key={option} value={option}>{DIARY_TYPE_LABELS[option]}</option>
            ))}
          </select>
        </label>
      </div>
      <textarea
        className="diary-lesson-input"
        rows={3}
        value={description}
        onChange={(event) => setDescription(event.target.value)}
        placeholder="What was taught in this period? e.g. Chapter 4 — Fractions, exercise 4B started…"
      />
      <button className="primary-button" onClick={() => void save()} disabled={saving}>
        {saving ? <Loader2 size={16} className="auth-spinner" /> : <Check size={16} />} Save diary entry
      </button>
    </section>
  );
}

type VerifyStudentOption = { id: string; full_name: string };

function VerifyCopyModal({ entry, onClose, onSaved, onToast }: {
  entry: TeacherDiaryEntry;
  onClose: () => void;
  onSaved: () => void;
  onToast: (message: string) => void;
}) {
  const [students, setStudents] = useState<VerifyStudentOption[]>([]);
  const [studentId, setStudentId] = useState('');
  const [copyStatus, setCopyStatus] = useState<CopyAudit['copy_status']>('matched');
  const [remarks, setRemarks] = useState('');
  const [outcome, setOutcome] = useState<CopyAudit['outcome']>('praise');
  const [stars, setStars] = useState('3');
  const [fineOn, setFineOn] = useState(false);
  const [fineAmount, setFineAmount] = useState('');
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    let active = true;
    void (async () => {
      const { data } = await supabase
        .from('students')
        .select('id, full_name')
        .eq('class_name', entry.class_name)
        .order('full_name');
      if (!active) return;
      const list = (data ?? []) as VerifyStudentOption[];
      setStudents(list);
    })();
    return () => { active = false; };
  }, [entry.class_name, entry.section_name]);

  const save = async () => {
    if (!studentId) { onToast('Pick the student whose copy you verified.'); return; }
    const chosen = students.find((student) => student.id === studentId);
    const parsedFine = Number(fineAmount);
    const payload = {
      diaryId: entry.id,
      studentId,
      studentName: chosen?.full_name ?? '',
      copyStatus,
      remarks,
      outcome,
      stars: outcome === 'praise' ? Math.min(Math.max(Number(stars) || 1, 1), 5) : null,
      fineAmount: outcome === 'fine' && fineOn && Number.isFinite(parsedFine) && parsedFine > 0 ? parsedFine : null,
    };
    if (outcome === 'fine' && (!payload.fineAmount || payload.fineAmount <= 0)) {
      onToast('Turn the fine on and enter an amount in Rs.');
      return;
    }
    setSaving(true);
    const { error } = await verifyStudentCopy(payload);
    setSaving(false);
    if (error) { onToast(error); return; }
    if (payload.outcome === 'praise') onToast(`${payload.stars} praise star${payload.stars === 1 ? '' : 's'} awarded to ${entry.created_by_name}.`);
    else if (payload.outcome === 'warning') onToast(`Official warning recorded for ${entry.created_by_name}.`);
    else onToast(`Fine of ${money(payload.fineAmount ?? 0)} recorded — it will be deducted from ${entry.created_by_name}'s salary.`);
    onSaved();
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal diary-verify-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow"><ClipboardCheck size={14} /> Verify Student Copy</span>
            <h2>{entry.class_name}{entry.section_name ? ` · ${entry.section_name}` : ''} · {entry.subject}</h2>
            <small>{DIARY_TYPE_LABELS[entry.entry_type]} · Period {entry.period_no} · {entry.entry_date} · {entry.created_by_name}</small>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>
        <small className="diary-lesson-quote">{entry.lesson_description}</small>

        <div className="diary-verify-form">
          <label className="control-field">Student
            <select value={studentId} onChange={(event) => setStudentId(event.target.value)}>
              <option value="">Pick a student from this class…</option>
              {students.map((student) => <option key={student.id} value={student.id}>{student.full_name}</option>)}
            </select>
          </label>
          <label className="control-field">Copy status
            <select value={copyStatus} onChange={(event) => setCopyStatus(event.target.value as CopyAudit['copy_status'])}>
              <option value="matched">{COPY_STATUS_LABELS.matched}</option>
              <option value="mismatch_incomplete">{COPY_STATUS_LABELS.mismatch_incomplete}</option>
            </select>
          </label>
          <label className="control-field">Outcome
            <select value={outcome} onChange={(event) => setOutcome(event.target.value as CopyAudit['outcome'])}>
              <option value="praise">{OUTCOME_LABELS.praise}</option>
              <option value="warning">{OUTCOME_LABELS.warning}</option>
              <option value="fine">{OUTCOME_LABELS.fine}</option>
            </select>
          </label>
          {outcome === 'praise' && (
            <label className="control-field">Gold stars
              <select value={stars} onChange={(event) => setStars(event.target.value)}>
                {[1, 2, 3, 4, 5].map((count) => <option key={count} value={count}>{'⭐'.repeat(count)} ({count})</option>)}
              </select>
            </label>
          )}
          {outcome === 'fine' && (
            <>
              <label className="control-field diary-fine-toggle">Apply fine to salary
                <button
                  type="button"
                  role="switch"
                  aria-checked={fineOn}
                  className={`diary-toggle${fineOn ? ' on' : ''}`}
                  onClick={() => setFineOn((current) => !current)}
                >
                  <span>{fineOn ? 'ON' : 'OFF'}</span>
                </button>
              </label>
              {fineOn && (
                <label className="control-field">Fine amount (Rs)
                  <input type="number" min="1" value={fineAmount} onChange={(event) => setFineAmount(event.target.value)} placeholder="e.g. 200" />
                </label>
              )}
            </>
          )}
          <label className="control-field diary-remarks-field">Remarks
            <textarea rows={2} value={remarks} onChange={(event) => setRemarks(event.target.value)} placeholder="What did you check? e.g. Copy complete and well presented." />
          </label>
        </div>

        {outcome === 'fine' && fineOn && (
          <p className="diary-fine-note"><TriangleAlert size={14} /> This fine will be deducted from {entry.created_by_name}&apos;s monthly salary and listed as “Diary Audit Fine” on the salary slip.</p>
        )}
        {outcome === 'warning' && (
          <p className="diary-fine-note"><MessageSquareWarning size={14} /> An official warning will be recorded on the teacher&apos;s performance board.</p>
        )}

        <div className="notice-preview-actions">
          <button className="primary-button" onClick={() => void save()} disabled={saving}>
            {saving ? <Loader2 size={16} className="auth-spinner" /> : <Check size={16} />} Record verification
          </button>
          <button className="secondary-button" onClick={onClose}>Cancel</button>
        </div>
      </section>
    </div>
  );
}
