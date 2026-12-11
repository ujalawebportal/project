import { useEffect, useMemo, useState } from 'react';
import { Loader as Loader2, Printer, X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import type { Student } from '@/lib/schoolTypes';
import { loadSchoolCalendar, type CalendarDay, type CalendarPolicy } from '@/lib/schoolCalendar';
import { DEFAULT_CALENDAR_POLICY, type AttendanceRecord } from '@/lib/attendance';
import { EMPTY_REPORT_CARD_ATTENDANCE, reportCardAttendanceFor } from '@/lib/reportCardAttendance';
import {
  buildClassResults,
  fetchExamMarks,
  fetchExamSubjects,
  passingPolicyFor,
  type ExamType,
  type StudentResult,
} from '@/lib/exams';
import { fetchConditionalPasses, type ConditionalPass } from '@/lib/examExtras';
import { fetchReportCardRemarks, resolveReportCardRemark } from '@/lib/reportCardRemarks';
import { useGradeRemarks } from '@/lib/gradeRemarksStore';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { ExamReportCardSheet } from '@/components/ExamReportCardSheet';

type BulkMode = 'class' | 'single' | 'range';

type PreparedPrint = {
  exam: ExamType;
  results: StudentResult[];
  conditional: Map<string, ConditionalPass>;
  remarkFor: (row: StudentResult) => string;
};

export function BulkReportPrintModal({ students, exams, onClose, onToast }: {
  students: Student[];
  exams: ExamType[];
  onClose: () => void;
  onToast: (message: string) => void;
}) {
  const [examId, setExamId] = useState(exams[0]?.id ?? '');
  const [className, setClassName] = useState('');
  const [sectionName, setSectionName] = useState('');
  const [mode, setMode] = useState<BulkMode>('class');
  const [studentQuery, setStudentQuery] = useState('');
  const [fromValue, setFromValue] = useState('');
  const [toValue, setToValue] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [printed, setPrinted] = useState<PreparedPrint | null>(null);

  const { remarks: bankRemarks } = useGradeRemarks();

  const classOptions = useMemo(
    () => Array.from(new Set(students.filter((student) => student.status === 'active').map((student) => student.class_name))).sort(),
    [students],
  );

  const sectionOptions = useMemo(
    () => Array.from(new Set(
      students
        .filter((student) => student.status === 'active' && student.class_name === className)
        .map((student) => student.section_name),
    )).sort(),
    [students, className],
  );

  // The chosen class (and section, when one is picked) drives every mode.
  const classStudents = useMemo(
    () => students.filter((student) =>
      student.status === 'active'
      && student.class_name === className
      && (!sectionName || student.section_name === sectionName)),
    [students, className, sectionName],
  );

  const selectedExam = exams.find((exam) => exam.id === examId) ?? null;

  const rollNumber = (student: Student) => (student.roll_number ?? '').trim();

  // "1–5" compares numerically when both ends are plain numbers so 2 sits between
  // 1 and 10; anything else (e.g. SD-2415–SD-2420) compares as text, and an exact
  // single value prints just that one card.
  const inRange = (student: Student) => {
    const from = fromValue.trim().toUpperCase();
    const to = toValue.trim().toUpperCase();
    if (!from && !to) return false;
    const roll = rollNumber(student).toUpperCase();
    const admission = student.admission_number.trim().toUpperCase();
    const isValue = (value: string) => roll === value || admission === value;
    if (from && to) {
      const numericFrom = Number(from);
      const numericTo = Number(to);
      const numericRoll = Number(roll);
      if (roll !== '' && Number.isFinite(numericFrom) && Number.isFinite(numericTo) && Number.isFinite(numericRoll)) {
        return numericRoll >= numericFrom && numericRoll <= numericTo;
      }
      const betweenRoll = roll !== '' && roll >= from && roll <= to;
      const betweenAdmission = admission >= from && admission <= to;
      return isValue(from) || isValue(to) || betweenRoll || betweenAdmission;
    }
    const single = from || to;
    return isValue(single);
  };

  const pickedStudents = useMemo(() => {
    if (!className) return [];
    if (mode === 'class') return classStudents;
    if (mode === 'single') {
      const term = studentQuery.trim().toLowerCase();
      if (term.length < 1) return [];
      return classStudents.filter((student) =>
        student.full_name.toLowerCase().includes(term)
        || rollNumber(student).toLowerCase() === term
        || student.admission_number.trim().toLowerCase() === term
        || student.id.toLowerCase() === term);
    }
    return classStudents.filter(inRange);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mode, classStudents, studentQuery, fromValue, toValue, className]);

  // The school calendar and the exam's own date range give every card its
  // attendance summary, exactly as the single report card prints it.
  const [attendanceContext, setAttendanceContext] = useState<{
    policy: CalendarPolicy;
    days: CalendarDay[];
    records: AttendanceRecord[];
    range: { start: string; end: string } | null;
  }>({ policy: DEFAULT_CALENDAR_POLICY, days: [], records: [], range: null });

  useEffect(() => {
    void (async () => {
      const { policy, days } = await loadSchoolCalendar();
      setAttendanceContext((current) => ({ ...current, policy, days }));
    })();
  }, []);

  useEffect(() => {
    if (!selectedExam?.period_start || !selectedExam?.period_end) {
      setAttendanceContext((current) => ({ ...current, records: [], range: null }));
      return;
    }
    let cancelled = false;
    void (async () => {
      try {
        const { data, error: loadError } = await supabase
          .from('school_attendance')
          .select('student_id, attendance_date, status')
          .gte('attendance_date', selectedExam.period_start!)
          .lte('attendance_date', selectedExam.period_end!);
        if (cancelled) return;
        setAttendanceContext((current) => ({
          ...current,
          records: loadError ? [] : ((data ?? []) as AttendanceRecord[]),
          range: { start: selectedExam.period_start!, end: selectedExam.period_end! },
        }));
      } catch {
        if (!cancelled) setAttendanceContext((current) => ({ ...current, records: [], range: null }));
      }
    })();
    return () => { cancelled = true; };
  }, [selectedExam]);

  const preparePrint = async () => {
    if (!selectedExam) { setError('Choose an exam first.'); return; }
    if (!className) { setError('Choose a class first.'); return; }
    if (pickedStudents.length === 0) { setError('No student matches this selection.'); return; }
    setBusy(true);
    setError(null);
    const [subjectResult, markResult, decisionResult, remarkResult] = await Promise.all([
      fetchExamSubjects(selectedExam.id),
      fetchExamMarks(selectedExam.id),
      fetchConditionalPasses(selectedExam.id),
      fetchReportCardRemarks(selectedExam.id),
    ]);
    const subjects = subjectResult.subjects.filter((subject) => subject.class_name === className);
    if (subjects.length === 0) {
      setBusy(false);
      setError('This exam has no subjects set up for the chosen class. Add them in Exams Setup first.');
      return;
    }
    const results = buildClassResults(pickedStudents, subjects, markResult.marks, passingPolicyFor(selectedExam))
      .sort((a, b) => a.student.full_name.localeCompare(b.student.full_name));
    const conditional = new Map<string, ConditionalPass>();
    for (const decision of decisionResult.decisions) conditional.set(decision.student_id, decision);
    const overrides = remarkResult.overrides;
    const remarkFor = (row: StudentResult) => resolveReportCardRemark({
      grade: row.grade,
      status: row.status,
      bank: bankRemarks,
      override: overrides.find((entry) => entry.student_id === row.student.id) ?? null,
    }).remark;
    setPrinted({ exam: selectedExam, results, conditional, remarkFor });
    setBusy(false);
    onToast(`Prepared ${results.length} report card${results.length === 1 ? '' : 's'} — each prints on its own page.`);
  };

  // The print document only exists while `printed` is set; the browser dialog is
  // opened on the next tick so the sheets are in the DOM first.
  const printSheet = usePrintSheet(printed !== null, printed ? (
    <>
      {printed.results.map((row) => {
        const summary = attendanceContext.range
          ? reportCardAttendanceFor({
              records: attendanceContext.records.filter((record) => record.student_id === row.student.id),
              start: attendanceContext.range.start,
              end: attendanceContext.range.end,
              policy: attendanceContext.policy,
              calendarDays: attendanceContext.days,
            })
          : EMPTY_REPORT_CARD_ATTENDANCE;
        return (
          <div className="bulk-report-page" key={row.student.id}>
            <ExamReportCardSheet
              student={row.student}
              exam={printed.exam}
              result={row}
              summary={summary}
              schoolDays={summary.schoolDays}
              conditional={printed.conditional.get(row.student.id) ?? null}
              remark={printed.remarkFor(row)}
            />
          </div>
        );
      })}
    </>
  ) : null);

  useEffect(() => {
    if (!printed) return;
    const timer = window.setTimeout(() => {
      window.print();
      setPrinted(null);
    }, 80);
    return () => window.clearTimeout(timer);
  }, [printed]);

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal bulk-print-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <span className="eyebrow"><Printer size={14} /> Bulk printing</span>
          <button className="close-button" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>
        <h2 className="mt-3 text-lg font-bold bulk-print-title">Print Report Cards</h2>
        <p className="mt-1 text-sm bulk-print-subtitle">
          Pick an exam and a class, choose who receives a card, then print — every card lands on its own page.
        </p>

        <div className="mt-4 flex flex-col gap-4">
          <div className="flex flex-wrap gap-4">
            <label className="control-field">Exam
              <select value={examId} onChange={(event) => setExamId(event.target.value)}>
                <option value="">Select an exam</option>
                {exams.map((exam) => <option key={exam.id} value={exam.id}>{exam.name}</option>)}
              </select>
            </label>
            <label className="control-field">Class
              <select value={className} onChange={(event) => { setClassName(event.target.value); setSectionName(''); }}>
                <option value="">Select a class</option>
                {classOptions.map((option) => <option key={option} value={option}>{option}</option>)}
              </select>
            </label>
            <label className="control-field">Section
              <select value={sectionName} onChange={(event) => setSectionName(event.target.value)}>
                <option value="">All sections</option>
                {sectionOptions.map((option) => <option key={option} value={option}>{option}</option>)}
              </select>
            </label>
          </div>

          <div className="bulk-print-modes" role="tablist">
            {([
              { id: 'class', label: 'Whole Class & Section', hint: 'Every active student in the class' },
              { id: 'single', label: 'Single Student', hint: 'By name, roll no. or admission ID' },
              { id: 'range', label: 'Custom Range', hint: 'From–to roll no. or admission ID' },
            ] as const).map((item) => (
              <button
                key={item.id}
                type="button"
                role="tab"
                aria-selected={mode === item.id}
                className={`bulk-print-mode ${mode === item.id ? 'active' : ''}`}
                onClick={() => setMode(item.id)}
              >
                <strong>{item.label}</strong>
                <small>{item.hint}</small>
              </button>
            ))}
          </div>

          {mode === 'single' && (
            <label className="control-field">Student (name, roll number or admission ID)
              <input
                value={studentQuery}
                onChange={(event) => setStudentQuery(event.target.value)}
                placeholder="e.g. Ahmed, 12 or SD-2415"
              />
            </label>
          )}

          {mode === 'range' && (
            <div className="flex flex-wrap gap-4">
              <label className="control-field">From (roll no. or admission ID)
                <input value={fromValue} onChange={(event) => setFromValue(event.target.value)} placeholder="e.g. 1 or SD-2415" />
              </label>
              <label className="control-field">To (roll no. or admission ID)
                <input value={toValue} onChange={(event) => setToValue(event.target.value)} placeholder="e.g. 5 or SD-2420" />
              </label>
            </div>
          )}

          {className && (
            <p className="bulk-print-count">
              {mode === 'single' && studentQuery.trim() === ''
                ? 'Type a name, roll number or admission ID above.'
                : pickedStudents.length === 0
                  ? 'No student matches this selection yet.'
                  : `${pickedStudents.length} student${pickedStudents.length === 1 ? '' : 's'} will receive a card.`}
            </p>
          )}

          {error && <p className="dmc-warning">{error}</p>}

          <div className="notice-preview-actions">
            <button type="button" className="secondary-button" onClick={onClose}>Close</button>
            <button type="button" className="primary-button" onClick={() => void preparePrint()} disabled={busy}>
              {busy ? <Loader2 size={16} className="animate-spin" /> : <Printer size={16} />}
              {printed ? 'Print again' : 'Prepare & print'}
            </button>
          </div>
        </div>
      </section>
      {printSheet}
    </div>
  );
}
