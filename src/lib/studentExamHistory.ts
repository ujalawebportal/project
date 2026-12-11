import { useCallback, useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import {
  buildClassResults,
  fetchExamTypes,
  positionLabel,
  type ExamMark,
  type ExamSubject,
  type ExamType,
} from '@/lib/exams';
import { studentAcademicHistory, type HistoryTerm } from '@/lib/examAnalytics';
import { fetchPromotionRecords, type PromotionRecord } from '@/lib/promotions';
import { useSession } from '@/lib/sessionContext';
import type { Student } from '@/lib/schoolTypes';

export type { HistoryTerm };

type SessionInfo = { id: string; session_name: string; is_current?: boolean };
type StudentMark = ExamMark & { session_id: string | null };

// One row of the Exams drawer: the session a set of marks was recorded in, the exam
// (term) they belong to, and the student's own standing in that exam.
export type ExamHistoryRow = {
  key: string;
  sessionName: string;
  className: string;
  examName: string;
  obtained: number;
  total: number;
  percentage: number;
  grade: string;
  position: string;
};

export type PreviousSessionSummary = {
  sessionName: string;
  fromClass: string;
  percentage: number | null;
  position: string | null;
  outcome: string;
};

// The student-scoped read of every mark the school keeps, with the session each mark
// was recorded in. The shared fetcher omits session_id, so this one asks for it
// directly — one round trip instead of one per exam per session.
async function fetchStudentExamMarks(studentId: string): Promise<{ marks: StudentMark[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_exam_marks')
      .select('id, exam_type_id, student_id, subject_id, class_name, obtained_marks, is_absent, paper_a_marks, paper_b_marks, grade, session_id')
      .eq('student_id', studentId);
    if (error) return { marks: [], error: 'The exam history could not be loaded.' };
    return { marks: (data ?? []) as StudentMark[], error: null };
  } catch {
    return { marks: [], error: 'Could not reach the school server. Check your connection and try again.' };
  }
}

const sessionNameFor = (sessionId: string | null | undefined, sessions: SessionInfo[]): string =>
  (sessionId ? sessions.find((session) => session.id === sessionId)?.session_name : null)
  ?? sessions.find((session) => session.is_current)?.session_name
  ?? '—';

// One exam's standing for this student, ranked among the class-mates who sat it —
// judged by the class recorded on the marks, the same way the gazette works.
function termStanding(params: {
  student: Student;
  students: Student[];
  term: HistoryTerm;
  exam: ExamType | undefined;
  subjects: ExamSubject[];
  marks: StudentMark[];
}): string {
  const { student, students, term, exam, subjects, marks } = params;
  const examSubjects = subjects.filter((subject) => subject.exam_type_id === term.examId && subject.class_name === term.className);
  if (examSubjects.length === 0 || !exam) return '—';
  const classMates = students.filter((candidate) =>
    marks.some((mark) => mark.student_id === candidate.id && mark.exam_type_id === term.examId && mark.class_name === term.className),
  );
  const results = buildClassResults(classMates, examSubjects, marks, {
    minPassPercentage: exam.min_pass_percentage,
    passingRule: exam.passing_rule,
  });
  const own = results.find((row) => row.student.id === student.id);
  return positionLabel(own?.position ?? null);
}

// Turns one student's marks into drawer rows, grouped by the session each mark was
// recorded in so promoted students' earlier years read under their own sessions.
export function buildExamHistoryRows(params: {
  student: Student;
  students: Student[];
  exams: ExamType[];
  subjects: (ExamSubject & { session_id?: string | null })[];
  marks: StudentMark[];
  sessions: SessionInfo[];
  currentSessionId: string | null;
}): ExamHistoryRow[] {
  const { student, students, exams, subjects, marks, sessions, currentSessionId } = params;
  const mine = marks.filter((mark) => mark.student_id === student.id);
  const rows: ExamHistoryRow[] = [];

  const bySession = new Map<string, StudentMark[]>();
  for (const mark of mine) {
    const key = mark.session_id ?? currentSessionId ?? '';
    const bucket = bySession.get(key) ?? [];
    bucket.push(mark);
    bySession.set(key, bucket);
  }

  for (const [sessionId, sessionMarks] of bySession) {
    const sessionSubjects = subjects.filter((subject) => !sessionId || subject.session_id === sessionId);
    const sessionExams = exams.filter((exam) => sessionMarks.some((mark) => mark.exam_type_id === exam.id));
    const terms = studentAcademicHistory({ student, exams: sessionExams, subjects: sessionSubjects as ExamSubject[], marks: sessionMarks });

    for (const term of terms) {
      rows.push({
        key: `${term.examId}:${sessionId || 'none'}`,
        sessionName: sessionNameFor(sessionId || null, sessions),
        className: term.className,
        examName: term.examName,
        obtained: term.totalObtained,
        total: term.totalMax,
        percentage: term.percentage,
        grade: term.grade,
        position: termStanding({ student, students, term, exam: exams.find((exam) => exam.id === term.examId), subjects: sessionSubjects as ExamSubject[], marks: sessionMarks }),
      });
    }
  }

  return rows.sort((a, b) => a.sessionName.localeCompare(b.sessionName) || a.examName.localeCompare(b.examName));
}

// The Previous Session Summary banner: how the student finished the year before this
// one — final overall percentage, class position in the last exam, and whether they
// were promoted outright or given a condition.
export function buildPreviousSessionSummary(params: {
  student: Student;
  students: Student[];
  exams: ExamType[];
  subjects: (ExamSubject & { session_id?: string | null })[];
  marks: StudentMark[];
  sessions: SessionInfo[];
  currentSessionId: string | null;
  promotions: PromotionRecord[];
}): PreviousSessionSummary | null {
  const { student, students, exams, subjects, marks, sessions, currentSessionId, promotions } = params;
  const mine = marks.filter((mark) => mark.student_id === student.id);
  const priorSessionIds = Array.from(new Set(
    mine.map((mark) => mark.session_id).filter((id): id is string => Boolean(id) && id !== currentSessionId),
  ));
  const ordered = priorSessionIds
    .map((id) => sessions.find((session) => session.id === id))
    .filter((session): session is SessionInfo => Boolean(session))
    .sort((a, b) => a.session_name.localeCompare(b.session_name));
  const prior = ordered[ordered.length - 1];
  if (!prior) return null;

  const promotion = promotions.find((record) => record.student_id === student.id);
  const priorMarks = mine.filter((mark) => mark.session_id === prior.id);
  const priorExamIds = Array.from(new Set(priorMarks.map((mark) => mark.exam_type_id)));
  const priorExams = exams.filter((exam) => priorExamIds.includes(exam.id));
  const priorSubjects = subjects.filter((subject) => subject.session_id === prior.id);
  const terms = studentAcademicHistory({ student, exams: priorExams, subjects: priorSubjects as ExamSubject[], marks: priorMarks });
  if (terms.length === 0) return null;

  // The final overall percentage averages every term's percentage on record, so a
  // student with three terms reads their year's whole performance, not just one exam.
  const withMarks = terms.filter((term) => term.totalMax > 0);
  const percentage = withMarks.length
    ? Math.round(withMarks.reduce((sum, term) => sum + term.percentage, 0) / withMarks.length)
    : null;

  const lastTerm = terms[terms.length - 1];
  const position = termStanding({
    student,
    students,
    term: lastTerm,
    exam: priorExams.find((exam) => exam.id === lastTerm.examId),
    subjects: priorSubjects as ExamSubject[],
    marks: priorMarks,
  });

  const outcomeLabel = promotion
    ? (promotion.outcome === 'conditional' ? 'Conditional' : promotion.outcome === 'passed_out' ? 'Passed out' : 'Promoted')
    : 'Promoted';

  return {
    sessionName: prior.session_name,
    fromClass: lastTerm.className || student.class_name,
    percentage,
    position: position === '—' ? null : position,
    outcome: promotion?.condition_note ? `${outcomeLabel} — ${promotion.condition_note}` : outcomeLabel,
  };
}

// The one hook both screens use: everything the Exams drawer needs for a student,
// loaded once and shaped ready for the table.
export function useStudentExamHistory(student: Student | null, students: Student[]): {
  loading: boolean;
  error: string | null;
  rows: ExamHistoryRow[];
  summary: PreviousSessionSummary | null;
} {
  const { sessions } = useSession();
  const studentId = student?.id ?? null;
  const [exams, setExams] = useState<ExamType[]>([]);
  const [subjects, setSubjects] = useState<(ExamSubject & { session_id: string | null })[]>([]);
  const [marks, setMarks] = useState<StudentMark[]>([]);
  const [promotions, setPromotions] = useState<PromotionRecord[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!studentId) return;
    let active = true;
    setLoading(true);
    setError(null);
    void (async () => {
      const [examTypes, subjectsResult, marksResult, promotionRecords] = await Promise.all([
        fetchExamTypes(),
        // Every session's subjects come down in one call: the session is what the
        // drawer groups by, so no session filter can be applied here.
        supabase.from('school_exam_subjects').select('id, exam_type_id, class_name, subject_name, max_marks, pass_marks, paper_split, paper_a_max, paper_b_max, is_compulsory, is_grade_only, is_optional, sort_order, session_id'),
        fetchStudentExamMarks(studentId),
        fetchPromotionRecords(200),
      ]);
      if (!active) return;
      const subjectError = subjectsResult.error ? 'The exam subjects could not be loaded.' : null;
      const firstError = examTypes.error || subjectError || marksResult.error || promotionRecords.error;
      if (firstError) {
        setError(firstError);
        setLoading(false);
        return;
      }
      setExams(examTypes.exams);
      setSubjects((subjectsResult.data ?? []) as (ExamSubject & { session_id: string | null })[]);
      setMarks(marksResult.marks);
      setPromotions(promotionRecords.records);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [studentId]);

  if (!student) return { loading: false, error, rows: [], summary: null };
  const currentSessionId = sessions.find((session) => session.is_current)?.id ?? null;
  const rows = buildExamHistoryRows({ student, students, exams, subjects, marks, sessions, currentSessionId });
  const summary = buildPreviousSessionSummary({ student, students, exams, subjects, marks, sessions, currentSessionId, promotions });
  return { loading, error, rows, summary };
}
