import { useEffect, useMemo, useRef, useState } from 'react';
import {
  CheckCircle2, ChevronDown, ChevronUp, ClipboardList, Copy, FileText, Layers,
  Loader as Loader2, Pencil, Printer, RefreshCw, Save, ScanLine, Sparkles, Trash2, X,
} from 'lucide-react';
import {
  buildAnswerKey, fetchCheckablePapers, isPaperChecker, maxOf, offlineGrade,
  requestAiCheck, saveCheckResult, saveMarksToExam, totalOf, type AnswerKeyItem,
  type CheckPaperRow, type CheckedItem,
} from '@/lib/paperChecking';
import { fetchExamSubjects, fetchExamTypes, type ExamSubject, type ExamType } from '@/lib/exams';
import { prepareImageFile, type PreparedImage } from '@/lib/paperImage';
import { useAuth } from '@/lib/auth';
import { useSession } from '@/lib/sessionContext';
import { useSchoolData } from '@/lib/schoolData';
import { usePrintSheet } from '@/lib/usePrintSheet';
import type { Student } from '@/lib/schoolTypes';

type Toast = (message: string) => void;

const STATUS_LABEL: Record<CheckedItem['status'], string> = {
  correct: 'Correct',
  partial: 'Partial',
  wrong: 'Wrong',
  manual: 'Manual check',
};

export type PhysicalSummary = {
  checkRef: string;
  paperTitle: string;
  studentName: string;
  className: string;
  checkedAt: string;
  checkedByRole: string;
  totalScore: number;
  totalMax: number;
  items: CheckedItem[];
};

function summaryText(check: PhysicalSummary): string {
  return [
    'PHYSICAL PAPER SUMMARY',
    `Ref: ${check.checkRef}`,
    `Paper: ${check.paperTitle}`,
    `Student: ${check.studentName} (${check.className})`,
    `Checked: ${check.checkedAt} · by ${check.checkedByRole}`,
    `Total: ${check.totalScore} / ${check.totalMax}`,
    '',
    'Question-wise marks:',
    ...check.items.map((item) => `Q${item.q_no} [${STATUS_LABEL[item.status]}] ${item.marks_obtained}/${item.max_marks}${item.remark ? ` — ${item.remark}` : ''}`),
  ].join('\n');
}

// The small slip printed onto the physical answer sheet. Only this block prints.
function SummarySlip({ check }: { check: PhysicalSummary }) {
  return (
    <div className="print-only pc-slip">
      <strong>Physical Paper Summary</strong>
      <span>Ref: {check.checkRef}</span>
      <span>Paper: {check.paperTitle}</span>
      <span>Student: {check.studentName} · {check.className}</span>
      <span>Checked: {check.checkedAt}</span>
      <span>Checked by: {check.checkedByRole}</span>
      <span>Total: {check.totalScore} / {check.totalMax}</span>
      <span>Marks: {check.items.map((item) => `Q${item.q_no}=${item.marks_obtained}/${item.max_marks}`).join('  ')}</span>
    </div>
  );
}

// The question-by-question result table, shared by the single flow and every batch
// sheet. Marks can be adjusted inline; MCQ letters typed offline re-score instantly.
function QuestionTable({
  items, gradeMode, onChange,
}: {
  items: CheckedItem[];
  gradeMode: 'ai' | 'offline';
  onChange: (index: number, next: Partial<CheckedItem>) => void;
}) {
  return (
    <div className="assistant-table-wrap">
      <table className="assistant-table pc-table">
        <thead>
          <tr><th>Q#</th><th>Type</th><th>Student answer</th><th>Status</th><th>Marks</th><th>Max</th><th>Remark</th></tr>
        </thead>
        <tbody>
          {items.map((item, index) => (
            <tr key={item.q_no} className={`pc-row-${item.status}`}>
              <td>{item.q_no}</td>
              <td>{item.qtype.toUpperCase()}</td>
              <td className="pc-answer-cell">
                {gradeMode === 'offline' && item.qtype === 'mcq' ? (
                  <input
                    className="pc-cell-input"
                    value={item.student_answer}
                    maxLength={40}
                    placeholder="e.g. B"
                    onChange={(event) => onChange(index, { student_answer: event.target.value })}
                  />
                ) : (
                  <span title={item.student_answer}>{item.student_answer || '—'}</span>
                )}
                {gradeMode === 'offline' && item.qtype !== 'mcq' && (
                  <input
                    className="pc-cell-input pc-quick-answer"
                    placeholder="What the student wrote (optional)"
                    value={item.student_answer}
                    onChange={(event) => onChange(index, { student_answer: event.target.value })}
                  />
                )}
              </td>
              <td><span className={`pc-status pc-status-${item.status}`}>{STATUS_LABEL[item.status]}</span></td>
              <td>
                {item.qtype === 'mcq' && gradeMode === 'offline' ? (
                  <span>{item.marks_obtained}</span>
                ) : (
                  <input
                    className="pc-cell-input pc-marks-input"
                    type="number"
                    min={0}
                    max={item.max_marks}
                    value={item.marks_obtained}
                    onChange={(event) => {
                      const marks = Number(event.target.value);
                      if (!Number.isFinite(marks)) return;
                      const clamped = Math.min(Math.max(marks, 0), item.max_marks);
                      const status: CheckedItem['status'] =
                        clamped === 0 ? 'wrong' : clamped === item.max_marks ? 'correct' : 'partial';
                      onChange(index, { marks_obtained: clamped, status });
                    }}
                  />
                )}
              </td>
              <td>{item.max_marks}</td>
              <td className="pc-remark-cell">
                <input
                  className="pc-cell-input"
                  value={item.remark}
                  maxLength={120}
                  placeholder="Short remark"
                  onChange={(event) => onChange(index, { remark: event.target.value })}
                />
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

// One uploaded answer sheet in the batch queue.
type BatchSheet = {
  id: string;
  fileName: string;
  image: PreparedImage | null;
  studentId: string;
  written: Record<number, string>;
  status: 'pending' | 'checking' | 'done';
  items: CheckedItem[] | null;
  gradeMode: 'ai' | 'offline';
  notice: string | null;
  savedRef: string | null;
};

// Tries to match a photo's file name to a student, so a folder named after the class
// list pre-fills most of the queue. "Ali Raza.jpg", "ali-raza_02" and "1024 = Ali Raza"
// all match the same child.
function matchStudentByName(fileName: string, candidates: Student[]): string {
  const stem = fileName.replace(/\.[a-z0-9]+$/i, '').toLowerCase();
  const digits = stem.match(/\d{2,}/);
  const normalize = (value: string) => value.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
  const byName = candidates.find((student) => {
    const name = normalize(student.full_name);
    return name.length > 2 && (stem.includes(name) || name.includes(stem));
  });
  if (byName) return byName.id;
  if (digits) {
    const byRoll = candidates.find((student) => (student.roll_number ?? '').trim() === digits[0]);
    if (byRoll) return byRoll.id;
  }
  return '';
}

export function CheckPaperTool({ onToast, initialPaperId, initialExamId, initialSubjectId }: { onToast: Toast; initialPaperId?: string; initialExamId?: string; initialSubjectId?: string }) {
  const { profile } = useAuth();
  const { students } = useSchoolData();
  const { selectedSessionId } = useSession();
  const role = profile?.role;

  const [papers, setPapers] = useState<CheckPaperRow[]>([]);
  const [papersError, setPapersError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);

  // Shared picks: paper, class, student (single flow), exam & subject for saving marks.
  const [flow, setFlow] = useState<'single' | 'batch'>('single');
  // A caller (the vault's "Check with AI", the marks sheet) can arrive with picks
  // already made; they are applied once the matching lists have loaded.
  const [paperId, setPaperId] = useState(initialPaperId ?? '');
  const [className, setClassName] = useState('');
  const [studentId, setStudentId] = useState('');
  const [examId, setExamId] = useState(initialExamId ?? '');
  const [subjectId, setSubjectId] = useState(initialSubjectId ?? '');

  // Single-sheet state.
  const [image, setImage] = useState<PreparedImage | null>(null);
  const [written, setWritten] = useState<Record<number, string>>({});
  const [checking, setChecking] = useState(false);
  const [items, setItems] = useState<CheckedItem[] | null>(null);
  const [gradeMode, setGradeMode] = useState<'ai' | 'offline'>('ai');
  const [notice, setNotice] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [summary, setSummary] = useState<PhysicalSummary | null>(null);

  // Batch state.
  const [sheets, setSheets] = useState<BatchSheet[]>([]);
  const [batchBusy, setBatchBusy] = useState(false);
  const [expandedId, setExpandedId] = useState<string | null>(null);
  const [batchNotice, setBatchNotice] = useState<string | null>(null);
  const [printSummary, setPrintSummary] = useState<PhysicalSummary | null>(null);

  const fileRef = useRef<HTMLInputElement | null>(null);
  const batchRef = useRef<HTMLInputElement | null>(null);

  const [exams, setExams] = useState<ExamType[]>([]);
  const [subjects, setSubjects] = useState<ExamSubject[]>([]);

  const allowed = isPaperChecker(role);

  useEffect(() => {
    if (!allowed) { setLoading(false); return; }
    let active = true;
    void fetchCheckablePapers().then((result) => {
      if (!active) return;
      setPapers(result.papers);
      setPapersError(result.error);
      // A pre-selected paper carries its class with it, so the student list is
      // already on the right class when the panel opens.
      if (initialPaperId) {
        const preset = result.papers.find((row) => row.id === initialPaperId);
        if (preset?.class_name) setClassName(preset.class_name);
      }
      setLoading(false);
    });
    return () => { active = false; };
  }, [allowed]);

  useEffect(() => {
    if (!allowed) return;
    let active = true;
    void fetchExamTypes().then((result) => { if (active) setExams(result.exams); });
    return () => { active = false; };
  }, [allowed]);

  const paper = papers.find((row) => row.id === paperId) ?? null;
  const key: AnswerKeyItem[] = useMemo(
    () => paper?.answer_key?.length ? paper.answer_key : (paper ? buildAnswerKey(paper.sections) : []),
    [paper],
  );

  const classOptions = useMemo(
    () => Array.from(new Set(papers.map((row) => row.class_name).filter(Boolean))).sort(),
    [papers],
  );
  const classStudents = useMemo(
    () => students
      .filter((student) => student.class_name === className && student.status === 'active')
      .sort((a, b) => a.full_name.localeCompare(b.full_name)),
    [students, className],
  );
  const student = classStudents.find((row) => row.id === studentId) ?? null;

  useEffect(() => {
    if (!examId) { setSubjects([]); return; }
    let active = true;
    void fetchExamSubjects(examId, selectedSessionId ?? undefined).then((result) => {
      if (!active) return;
      setSubjects(result.subjects.filter((row) => row.class_name === className && !row.is_grade_only));
    });
    return () => { active = false; };
  }, [examId, className, selectedSessionId]);

  const pickImage = async (file: File | undefined) => {
    if (!file) return;
    setNotice(null);
    const result = await prepareImageFile(file);
    if ('error' in result) { setNotice(result.error); return; }
    setImage(result.image);
  };

  const pickBatchFiles = async (files: FileList | null | undefined) => {
    if (!files || files.length === 0) return;
    setBatchNotice(null);
    const prepared: BatchSheet[] = [];
    for (const file of Array.from(files).slice(0, 30)) {
      const result = await prepareImageFile(file);
      if ('error' in result) {
        prepared.push({
          id: `${file.name}-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
          fileName: file.name,
          image: null,
          studentId: '',
          written: {},
          status: 'pending',
          items: null,
          gradeMode: 'offline',
          notice: result.error,
          savedRef: null,
        });
        continue;
      }
      prepared.push({
        id: `${file.name}-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
        fileName: file.name,
        image: result.image,
        // A photo named after the child pre-selects that child's row.
        studentId: className ? matchStudentByName(file.name, classStudents) : '',
        written: {},
        status: 'pending',
        items: null,
        gradeMode: 'offline',
        notice: null,
        savedRef: null,
      });
    }
    setSheets((current) => [...current, ...prepared]);
  };

  const updateSheet = (id: string, next: Partial<BatchSheet>) => {
    setSheets((current) => current.map((sheet) => (sheet.id === id ? { ...sheet, ...next } : sheet)));
  };

  const updateSheetItem = (id: string, index: number, patch: Partial<CheckedItem>) => {
    setSheets((current) => current.map((sheet) => {
      if (sheet.id !== id || !sheet.items) return sheet;
      const next = [...sheet.items];
      next[index] = { ...next[index], ...patch };
      return { ...sheet, items: next };
    }));
  };

  // Grades one sheet: AI reads the photo against the key; without a photo (or when the
  // AI is out of quota or unreachable) the offline checklist takes over.
  const checkOne = async (sheet: BatchSheet, forceOffline = false): Promise<void> => {
    const sheetStudent = classStudents.find((row) => row.id === sheet.studentId) ?? null;
    if (!sheetStudent) {
      updateSheet(sheet.id, { notice: 'Choose the student for this sheet first.' });
      return;
    }
    if (key.length === 0) {
      updateSheet(sheet.id, { notice: 'This paper has no answer key yet.' });
      return;
    }
    updateSheet(sheet.id, { status: 'checking', notice: null });
    if (sheet.image && !forceOffline) {
      const result = await requestAiCheck({
        role: profile?.role ?? 'teacher',
        key,
        paperTitle: paper?.title ?? '',
        studentName: sheetStudent.full_name,
        image: { mimeType: sheet.image.mimeType, base64: sheet.image.base64 },
      });
      if (result.status === 'ok') {
        if (result.items.length > 0) {
          updateSheet(sheet.id, { status: 'done', items: result.items, gradeMode: 'ai', savedRef: null });
          return;
        }
        updateSheet(sheet.id, {
          status: 'done',
          items: offlineGrade(key, sheet.written),
          gradeMode: 'offline',
          notice: 'The smart assistant returned an empty check for this sheet — the offline checklist was used instead.',
          savedRef: null,
        });
        return;
      }
      if (result.status === 'denied') {
        updateSheet(sheet.id, { status: 'pending', notice: result.message });
        return;
      }
      updateSheet(sheet.id, {
        status: 'done',
        items: offlineGrade(key, sheet.written),
        gradeMode: 'offline',
        notice: `${result.message} The built-in offline checklist was used for this sheet.`,
        savedRef: null,
      });
      return;
    }
    updateSheet(sheet.id, { status: 'done', items: offlineGrade(key, sheet.written), gradeMode: 'offline', savedRef: null });
  };

  // The whole queue is worked one sheet at a time so the AI is never hammered with
  // parallel requests — that is what trips the per-minute limits.
  const checkAll = async (forceOffline: boolean) => {
    if (!paper || key.length === 0) return;
    const missing = sheets.filter((sheet) => !sheet.studentId).length;
    if (missing > 0) setBatchNotice(`${missing} sheet${missing === 1 ? '' : 's'} have no student chosen yet — they will be skipped.`);
    setBatchBusy(true);
    for (const sheet of sheets) {
      if (!sheet.studentId) continue;
      await checkOne(sheet, forceOffline);
    }
    setBatchBusy(false);
  };

  const total = items ? totalOf(items) : 0;
  const totalMax = items ? maxOf(items) : 0;

  const buildSummary = (studentName: string, sheetClass: string, items: CheckedItem[], ref: string): PhysicalSummary => ({
    checkRef: ref,
    paperTitle: paper?.title ?? '',
    studentName,
    className: sheetClass,
    checkedAt: new Date().toLocaleString(),
    checkedByRole: profile?.role ?? '',
    totalScore: totalOf(items),
    totalMax: maxOf(items),
    items,
  });

  const persistSingle = async () => {
    if (!items || !paper || !student || !profile) return;
    setSaving(true);
    const result = await saveCheckResult({
      paperId: paper.id,
      studentId: student.id,
      className: className || student.class_name,
      mode: gradeMode,
      totalScore: total,
      totalMax,
      results: items,
      checkedByName: profile.full_name || profile.username || 'Staff',
      checkedByRole: profile.role,
    });
    setSaving(false);
    if (result.error) { onToast(`The check was not saved: ${result.error}`); return; }
    setSummary(buildSummary(student.full_name, className || student.class_name, items, result.ref ?? '—'));
    onToast('Paper check saved. The summary slip is ready to copy or print.');
  };

  const persistSheet = async (sheet: BatchSheet) => {
    if (!sheet.items || !paper || !profile) return;
    const sheetStudent = classStudents.find((row) => row.id === sheet.studentId);
    if (!sheetStudent) { onToast('Choose the student for this sheet first.'); return; }
    const result = await saveCheckResult({
      paperId: paper.id,
      studentId: sheetStudent.id,
      className: className || sheetStudent.class_name,
      mode: sheet.gradeMode,
      totalScore: totalOf(sheet.items),
      totalMax: maxOf(sheet.items),
      results: sheet.items,
      checkedByName: profile.full_name || profile.username || 'Staff',
      checkedByRole: profile.role,
    });
    if (result.error) { onToast(`The check was not saved: ${result.error}`); return; }
    updateSheet(sheet.id, { savedRef: result.ref ?? '—' });
    onToast(`Saved check for ${sheetStudent.full_name}.`);
  };

  const saveExamMarksFor = async (studentIdFor: string, obtained: number): Promise<string | null> => {
    if (!examId || !subjectId) return 'Choose the exam and subject to save into first.';
    const result = await saveMarksToExam({
      examTypeId: examId,
      subjectId,
      studentId: studentIdFor,
      className,
      obtained,
      sessionId: selectedSessionId,
    });
    return result.error;
  };

  const saveSingleExam = async () => {
    if (!items || !student) return;
    const error = await saveExamMarksFor(student.id, total);
    if (error) { onToast(`Marks were not saved: ${error}`); return; }
    onToast(`Saved ${total} marks to the exam record.`);
  };

  const saveBatchExam = async () => {
    if (!examId || !subjectId) { onToast('Choose the exam and subject to save into first.'); return; }
    const done = sheets.filter((sheet) => sheet.status === 'done' && sheet.items && sheet.studentId);
    if (done.length === 0) { onToast('No checked sheets to save yet.'); return; }
    setBatchBusy(true);
    let saved = 0;
    const failures: string[] = [];
    for (const sheet of done) {
      const error = await saveExamMarksFor(sheet.studentId, totalOf(sheet.items ?? []));
      if (error) failures.push(`${sheet.fileName}: ${error}`);
      else saved += 1;
    }
    setBatchBusy(false);
    onToast(failures.length === 0
      ? `Saved marks for ${saved} student${saved === 1 ? '' : 's'} to the exam.`
      : `Saved ${saved}. Could not save: ${failures[0]}${failures.length > 1 ? ` (+${failures.length - 1} more)` : ''}`);
  };

  usePrintSheet(summary !== null || printSummary !== null, <>{summary && <SummarySlip check={summary} />}{printSummary && <SummarySlip check={printSummary} />}</>);

  useEffect(() => {
    if (!summary && !printSummary) return;
    const timer = window.setTimeout(() => {
      window.print();
      setSummary(null);
      setPrintSummary(null);
    }, 80);
    return () => window.clearTimeout(timer);
  }, [summary, printSummary]);

  if (!allowed) {
    return <p className="pc-notice">Paper checking is available to the administrator, teachers and the office assistant only.</p>;
  }
  if (loading) return <p className="pc-empty">Opening the papers…</p>;
  if (papersError) return <p className="pc-notice">{papersError}</p>;

  const doneCount = sheets.filter((sheet) => sheet.status === 'done').length;

  return (
    <div className="pc-tool">
      <div className="pc-steps">
        <label className="form-field"><span>1 · Question paper</span>
          <select value={paperId} onChange={(event) => { setPaperId(event.target.value); setItems(null); setSummary(null); setSheets([]); }}>
            <option value="">Choose a saved paper…</option>
            {papers.map((row) => (
              <option key={row.id} value={row.id}>
                {row.title} {row.answer_key?.length ? '· key saved' : '· no key'}
              </option>
            ))}
          </select>
        </label>
        <label className="form-field"><span>2 · Class</span>
          <select value={className} onChange={(event) => { setClassName(event.target.value); setStudentId(''); }}>
            <option value="">Choose class…</option>
            {classOptions.map((option) => <option key={option} value={option}>{option}</option>)}
          </select>
        </label>
        {flow === 'single' ? (
          <label className="form-field"><span>Student</span>
            <select value={studentId} onChange={(event) => setStudentId(event.target.value)} disabled={!className}>
              <option value="">Choose student…</option>
              {classStudents.map((row) => (
                <option key={row.id} value={row.id}>{row.full_name}{row.roll_number ? ` · Roll ${row.roll_number}` : ''}</option>
              ))}
            </select>
          </label>
        ) : (
          <div className="pc-flow-toggle-wrap">
            <span className="pc-flow-hint">{classStudents.length} active student{classStudents.length === 1 ? '' : 's'} in this class</span>
          </div>
        )}
      </div>

      <div className="pc-flow-toggle">
        <button className={`pc-flow-tab ${flow === 'single' ? 'active' : ''}`} type="button" onClick={() => setFlow('single')}>
          <ScanLine size={14} /> Single sheet
        </button>
        <button className={`pc-flow-tab ${flow === 'batch' ? 'active' : ''}`} type="button" onClick={() => setFlow('batch')}>
          <Layers size={14} /> Batch — many sheets
        </button>
      </div>

      {paper && key.length === 0 && (
        <p className="pc-notice">This paper has no answer key saved. Re-save it from the Generator tab so a key is stored, then come back.</p>
      )}

      {/* ---------------------------------------------------------------- */}
      {/* Batch flow                                                       */}
      {/* ---------------------------------------------------------------- */}
      {flow === 'batch' && paper && key.length > 0 && (
        <div className="pc-batch">
          <input
            ref={batchRef}
            type="file"
            accept="image/*"
            multiple
            capture="environment"
            className="pc-file-input"
            onChange={(event) => { void pickBatchFiles(event.target.files); event.target.value = ''; }}
          />
          <div className="pc-check-row">
            <button className="ghost-button" type="button" onClick={() => batchRef.current?.click()} disabled={batchBusy}>
              <ScanLine size={15} /> Upload answer sheets ({sheets.length})
            </button>
            <button className="primary-button" type="button" onClick={() => void checkAll(false)} disabled={batchBusy || sheets.length === 0 || !className}>
              {batchBusy ? <Loader2 size={16} className="assistant-spin" /> : <Sparkles size={16} />}
              {batchBusy ? 'Checking the queue…' : 'Check all with AI'}
            </button>
            <button className="ghost-button" type="button" onClick={() => void checkAll(true)} disabled={batchBusy || sheets.length === 0 || !className}>
              <ClipboardList size={15} /> Grade all offline
            </button>
            {sheets.length > 0 && (
              <button className="ghost-button pc-danger-ghost" type="button" onClick={() => { setSheets([]); setBatchNotice(null); }} disabled={batchBusy}>
                <Trash2 size={15} /> Clear queue
              </button>
            )}
          </div>
          {!className && <p className="pc-hint">Choose the class first so each sheet can be matched to a student.</p>}
          {batchNotice && <p className="pc-notice">{batchNotice}</p>}
          {sheets.length === 0 && (
            <p className="pc-empty">Upload several solved answer sheets at once. A photo file named after the student (e.g. "Ali Raza.jpg") is matched to that student automatically.</p>
          )}

          {sheets.map((sheet, index) => {
            const sheetStudent = classStudents.find((row) => row.id === sheet.studentId) ?? null;
            const sheetTotal = sheet.items ? totalOf(sheet.items) : 0;
            const sheetMax = sheet.items ? maxOf(sheet.items) : 0;
            const expanded = expandedId === sheet.id;
            return (
              <div className={`pc-sheet ${expanded ? 'open' : ''}`} key={sheet.id}>
                <div className="pc-sheet-head">
                  <button className="pc-sheet-toggle" type="button" onClick={() => setExpandedId(expanded ? null : sheet.id)}>
                    {expanded ? <ChevronUp size={15} /> : <ChevronDown size={15} />}
                    <span className="pc-sheet-name">#{index + 1} · {sheet.fileName}</span>
                  </button>
                  <select
                    className="pc-sheet-student"
                    value={sheet.studentId}
                    onChange={(event) => updateSheet(sheet.id, { studentId: event.target.value, status: 'pending', items: null, savedRef: null })}
                    disabled={batchBusy}
                  >
                    <option value="">Choose student…</option>
                    {classStudents.map((row) => (
                      <option key={row.id} value={row.id}>{row.full_name}{row.roll_number ? ` · Roll ${row.roll_number}` : ''}</option>
                    ))}
                  </select>
                  <span className={`pc-sheet-state state-${sheet.status}`}>
                    {sheet.status === 'checking' && <Loader2 size={13} className="assistant-spin" />}
                    {sheet.status === 'done' ? `${sheetTotal} / ${sheetMax}` : sheet.status === 'checking' ? 'Checking…' : sheet.image ? 'Ready' : 'No photo'}
                  </span>
                  <button className="pc-sheet-remove" type="button" aria-label="Remove sheet" onClick={() => setSheets((current) => current.filter((row) => row.id !== sheet.id))} disabled={batchBusy}>
                    <X size={14} />
                  </button>
                </div>

                {sheet.notice && <p className="pc-notice">{sheet.notice}</p>}

                {expanded && (
                  <div className="pc-sheet-body">
                    {sheet.image && <img className="pc-sheet-thumb" src={sheet.image.preview} alt={`Answer sheet ${sheet.fileName}`} />}
                    {sheet.status !== 'done' ? (
                      <div className="pc-quickentry">
                        <span>Offline quick-entry for this sheet (MCQ letters are auto-scored)</span>
                        <div className="pc-quickentry-grid">
                          {key.map((item) => (
                            <label key={item.q_no} className="pc-quickentry-cell">
                              <span>Q{item.q_no}{item.qtype === 'mcq' ? ' (MCQ)' : ''}</span>
                              <input
                                value={sheet.written[item.q_no] ?? ''}
                                maxLength={40}
                                placeholder={item.qtype === 'mcq' ? 'B' : 'answer'}
                                onChange={(event) => updateSheet(sheet.id, { written: { ...sheet.written, [item.q_no]: event.target.value } })}
                              />
                            </label>
                          ))}
                        </div>
                      </div>
                    ) : sheet.items && (
                      <>
                        <QuestionTable
                          items={sheet.items}
                          gradeMode={sheet.gradeMode}
                          onChange={(index, patch) => {
                            const current = sheet.items?.[index];
                            if (!current) return;
                            // An MCQ letter typed in the offline checklist re-grades that question.
                            if (sheet.gradeMode === 'offline' && current.qtype === 'mcq' && patch.student_answer !== undefined) {
                              const graded = offlineGrade(key, { ...sheet.written, [current.q_no]: patch.student_answer });
                              const match = graded.find((entry) => entry.q_no === current.q_no);
                              if (match) {
                                updateSheetItem(sheet.id, index, { ...patch, status: match.status, marks_obtained: match.marks_obtained, remark: match.remark });
                                updateSheet(sheet.id, { written: { ...sheet.written, [current.q_no]: patch.student_answer } });
                                return;
                              }
                            }
                            updateSheetItem(sheet.id, index, patch);
                          }}
                        />
                        <div className="pc-save-row">
                          <div className="pc-sheet-actions">
                            <button className="ghost-button" type="button" onClick={() => void checkOne(sheet, sheet.gradeMode === 'offline')} disabled={batchBusy || !sheetStudent}>
                              <RefreshCw size={15} /> Re-check
                            </button>
                            <button className="ghost-button" type="button" onClick={() => { void persistSheet(sheet); }} disabled={!sheetStudent}>
                              <Save size={15} /> {sheet.savedRef ? `Saved · ${sheet.savedRef}` : 'Save check'}
                            </button>
                            {sheet.savedRef && sheet.savedRef !== '—' && (
                              <>
                                <button className="ghost-button" type="button" onClick={() => void navigator.clipboard.writeText(summaryText(buildSummary(sheetStudent?.full_name ?? '', className || (sheetStudent?.class_name ?? ''), sheet.items ?? [], sheet.savedRef ?? '—'))).then(() => onToast('Summary copied — paste it anywhere.'), () => onToast('Could not copy. Print the slip instead.'))}>
                                  <Copy size={15} /> Copy summary
                                </button>
                                <button className="ghost-button" type="button" onClick={() => setPrintSummary(buildSummary(sheetStudent?.full_name ?? '', className || (sheetStudent?.class_name ?? ''), sheet.items ?? [], sheet.savedRef ?? '—'))}>
                                  <Printer size={15} /> Print slip
                                </button>
                              </>
                            )}
                          </div>
                        </div>
                      </>
                    )}
                  </div>
                )}
              </div>
            );
          })}

          {doneCount > 0 && (
            <div className="pc-exam-save pc-batch-saveall">
              <select value={examId} onChange={(event) => { setExamId(event.target.value); setSubjectId(''); }}>
                <option value="">Exam…</option>
                {exams.map((exam) => <option key={exam.id} value={exam.id}>{exam.name}</option>)}
              </select>
              <select value={subjectId} onChange={(event) => setSubjectId(event.target.value)} disabled={!examId}>
                <option value="">Subject…</option>
                {subjects.map((subject) => (
                  <option key={subject.id} value={subject.id}>{subject.subject_name} (max {subject.max_marks})</option>
                ))}
              </select>
              <button className="primary-button" type="button" onClick={() => void saveBatchExam()} disabled={batchBusy || !examId || !subjectId}>
                <CheckCircle2 size={16} /> Save all {doneCount} to Exam
              </button>
            </div>
          )}
        </div>
      )}

      {/* ---------------------------------------------------------------- */}
      {/* Single-sheet flow                                                */}
      {/* ---------------------------------------------------------------- */}
      {flow === 'single' && paper && key.length > 0 && (
        <>
          <div className="pc-check-row">
            <input
              ref={fileRef}
              type="file"
              accept="image/*"
              capture="environment"
              className="pc-file-input"
              onChange={(event) => { void pickImage(event.target.files?.[0]); event.target.value = ''; }}
            />
            <button className="ghost-button" type="button" onClick={() => fileRef.current?.click()} disabled={checking}>
              <ScanLine size={15} /> {image ? 'Change sheet photo' : 'Upload sheet photo'}
            </button>
            <button className="primary-button" type="button" onClick={() => {
              if (!paper || !profile) return;
              if (!student) { setNotice('Choose the student whose sheet is being checked.'); return; }
              setChecking(true);
              setNotice(null);
              setSummary(null);
              void (async () => {
                if (image) {
                  const result = await requestAiCheck({
                    role: profile.role,
                    key,
                    paperTitle: paper.title,
                    studentName: student.full_name,
                    image: { mimeType: image.mimeType, base64: image.base64 },
                  });
                  setChecking(false);
                  if (result.status === 'ok' && result.items.length > 0) { setItems(result.items); setGradeMode('ai'); return; }
                  if (result.status === 'denied') { setNotice(result.message); return; }
                  if (result.status === 'ok') {
                    setNotice('The smart assistant returned an empty check — the built-in offline checklist is shown instead.');
                  } else {
                    setNotice(`${result.message} The built-in offline checklist is shown instead.`);
                  }
                  setItems(offlineGrade(key, written));
                  setGradeMode('offline');
                  return;
                }
                setChecking(false);
                setItems(offlineGrade(key, written));
                setGradeMode('offline');
              })();
            }} disabled={checking || !student}>
              {checking ? <Loader2 size={16} className="assistant-spin" /> : <Sparkles size={16} />}
              {checking ? 'Checking…' : image ? 'Check with AI (Gemini Vision)' : 'Open offline checklist'}
            </button>
          </div>

          {image && <p className="pc-photo-note">Sheet photo attached — AI checking will read it against the saved answer key.</p>}
          {notice && <p className="pc-notice">{notice}</p>}

          {items === null && !image && (
            <div className="pc-quickentry">
              <span>Offline quick-entry (optional, before checking)</span>
              <div className="pc-quickentry-grid">
                {key.map((item) => (
                  <label key={item.q_no} className="pc-quickentry-cell">
                    <span>Q{item.q_no}{item.qtype === 'mcq' ? ' (MCQ)' : ''}</span>
                    <input
                      value={written[item.q_no] ?? ''}
                      maxLength={40}
                      placeholder={item.qtype === 'mcq' ? 'B' : 'answer'}
                      onChange={(event) => setWritten((current) => ({ ...current, [item.q_no]: event.target.value }))}
                    />
                  </label>
                ))}
              </div>
            </div>
          )}

          {items && (
            <div className="pc-result">
              <div className="pc-result-head">
                <strong>{gradeMode === 'ai' ? 'AI-checked result' : 'Offline checklist'} — adjust any marks, then save</strong>
                <span className="pc-total">{total} / {totalMax}</span>
              </div>
              <QuestionTable
                items={items}
                gradeMode={gradeMode}
                onChange={(index, patch) => {
                  setItems((current) => {
                    if (!current) return current;
                    const next = [...current];
                    next[index] = { ...next[index], ...patch };
                    return next;
                  });
                }}
              />
              <div className="pc-save-row">
                <button className="primary-button" type="button" onClick={() => void persistSingle()} disabled={saving || !student}>
                  {saving ? <Loader2 size={16} className="assistant-spin" /> : <Save size={16} />}
                  {saving ? 'Saving…' : 'Save check & summary'}
                </button>
                <div className="pc-exam-save">
                  <select value={examId} onChange={(event) => { setExamId(event.target.value); setSubjectId(''); }}>
                    <option value="">Exam…</option>
                    {exams.map((exam) => <option key={exam.id} value={exam.id}>{exam.name}</option>)}
                  </select>
                  <select value={subjectId} onChange={(event) => setSubjectId(event.target.value)} disabled={!examId}>
                    <option value="">Subject…</option>
                    {subjects.map((subject) => (
                      <option key={subject.id} value={subject.id}>{subject.subject_name} (max {subject.max_marks})</option>
                    ))}
                  </select>
                  <button className="ghost-button" type="button" onClick={() => void saveSingleExam()} disabled={!examId || !subjectId}>
                    <CheckCircle2 size={15} /> Save Marks to Exam
                  </button>
                </div>
              </div>

              {summary && (
                <div className="pc-summary">
                  <div className="pc-summary-head">
                    <strong>Physical Paper Summary</strong>
                    <span className="pc-total">{summary.totalScore} / {summary.totalMax}</span>
                  </div>
                  <ul className="pc-summary-facts">
                    <li><FileText size={14} /> Ref: {summary.checkRef}</li>
                    <li>Paper: {summary.paperTitle}</li>
                    <li>Student: {summary.studentName} · {summary.className}</li>
                    <li>Checked: {summary.checkedAt} · by {summary.checkedByRole}</li>
                    <li>Marks: {summary.items.map((item) => `Q${item.q_no}=${item.marks_obtained}/${item.max_marks}`).join('  ')}</li>
                  </ul>
                  <div className="pc-summary-actions">
                    <button className="ghost-button" type="button" onClick={() => void navigator.clipboard.writeText(summaryText(summary)).then(() => onToast('Summary copied — paste it anywhere.'), () => onToast('Could not copy. Print the slip instead.'))}>
                      <Copy size={15} /> Copy summary
                    </button>
                    <button className="ghost-button" type="button" onClick={() => setSummary({ ...summary })}>
                      <Printer size={15} /> Print slip
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}
        </>
      )}

      {!paperId && papers.length === 0 && (
        <p className="pc-empty">No saved papers yet. Generate one in the Question Paper module and save it to the vault first.</p>
      )}
      {paper && key.length > 0 && flow === 'single' && items === null && (
        <p className="pc-hint"><Pencil size={14} /> With a photo the AI reads the sheet against the answer key. Without one, the offline checklist opens: MCQs are auto-scored as letters are typed, and subjective questions get 1-tap marks.</p>
      )}
    </div>
  );
}

