import { supabase } from '@/lib/supabase';
import type { PaperSection } from '@/lib/quizPaper';
import type { UserRole } from '@/lib/auth';

// AI & Offline Paper Checking. A saved question paper carries a structured answer key,
// the School Assistant reads a photo of a solved answer sheet against it (Gemini Vision
// through the school-assistant edge function), and a built-in offline checklist takes
// over whenever the AI is out of quota or unreachable.

// The three roles allowed to check papers. The database enforces the same list.
export const CHECKER_ROLES: UserRole[] = ['admin', 'teacher', 'office_assistant'];

export const isPaperChecker = (role: UserRole | undefined) =>
  !!role && CHECKER_ROLES.includes(role);

export type AnswerKeyItem = {
  q_no: number;
  qtype: 'mcq' | 'short' | 'long';
  answer: string;
  rubric: string;
  max_marks: number;
};

export type CheckedItem = {
  q_no: number;
  qtype: 'mcq' | 'short' | 'long';
  student_answer: string;
  status: 'correct' | 'partial' | 'wrong' | 'manual';
  marks_obtained: number;
  max_marks: number;
  remark: string;
};

export type CheckPaperRow = {
  id: string;
  title: string;
  subject: string;
  class_name: string;
  time_allowed: string;
  total_marks: string;
  sections: PaperSection[];
  answer_key: AnswerKeyItem[] | null;
  status: 'draft' | 'sealed' | 'released';
  created_by_name: string;
};

// ---------------------------------------------------------------------------
// Answer key: derived from the paper's own sections, and saved alongside it
// ---------------------------------------------------------------------------

function questionType(question: { options: string[] }, index: number): AnswerKeyItem['qtype'] {
  if (question.options.length > 0) return 'mcq';
  // Sections usually arrive as A) MCQs, B) short, C) long; short questions are the
  // low-mark ones, everything else is graded like an essay.
  void index;
  return 'short';
}

export function buildAnswerKey(sections: PaperSection[]): AnswerKeyItem[] {
  const key: AnswerKeyItem[] = [];
  let qNo = 1;
  for (const section of sections) {
    for (const question of section.questions) {
      const qtype = section.heading.toLowerCase().includes('long')
        ? 'long'
        : questionType(question, qNo);
      const marks = Number(question.marks);
      key.push({
        q_no: qNo,
        qtype,
        answer: question.answer,
        rubric: '',
        max_marks: Number.isFinite(marks) && marks > 0 ? marks : 1,
      });
      qNo += 1;
    }
  }
  return key;
}

export async function saveAnswerKey(paperId: string, key: AnswerKeyItem[]): Promise<{ error: string | null }> {
  const { error } = await supabase.rpc('papervault_update_answer_key', {
    p_id: paperId,
    p_answer_key: key,
  });
  return { error: error?.message ?? null };
}

// ---------------------------------------------------------------------------
// Vault papers, read for checking through the SECURITY DEFINER helper
// ---------------------------------------------------------------------------

export async function fetchCheckablePapers(): Promise<{ papers: CheckPaperRow[]; error: string | null }> {
  const { data, error } = await supabase.rpc('checkpaper_list_papers');
  if (error) return { papers: [], error: error.message };
  return { papers: (data ?? []) as unknown as CheckPaperRow[], error: null };
}

// ---------------------------------------------------------------------------
// Gemini Vision checking, through the school-assistant edge function
// ---------------------------------------------------------------------------

export type CheckOutcome =
  | { status: 'ok'; items: CheckedItem[] }
  | { status: 'fallback'; message: string }
  | { status: 'denied'; message: string };

const CHECK_TIMEOUT_MS = 60000;

export async function requestAiCheck(params: {
  role: UserRole;
  key: AnswerKeyItem[];
  paperTitle: string;
  studentName: string;
  image: { mimeType: string; base64: string };
}): Promise<CheckOutcome> {
  const url = import.meta.env.VITE_SUPABASE_URL as string | undefined;
  const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined;
  if (!url || !anonKey) {
    return { status: 'fallback', message: 'The smart assistant is not connected on this device.' };
  }

  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), CHECK_TIMEOUT_MS);
  let payload: { check?: unknown; error?: string; message?: string } = {};
  let ok = false;
  let status = 0;
  try {
    const response = await fetch(`${url}/functions/v1/school-assistant`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${anonKey}` },
      body: JSON.stringify({
        task: 'check_paper',
        role: params.role,
        today: new Date().toISOString().slice(0, 10),
        paper_title: params.paperTitle,
        student_name: params.studentName,
        answer_key: params.key,
        image: params.image,
      }),
      signal: controller.signal,
    });
    ok = response.ok;
    status = response.status;
    try {
      payload = await response.json();
    } catch {
      payload = {};
    }
  } catch (error) {
    const aborted = error instanceof DOMException && error.name === 'AbortError';
    return {
      status: 'fallback',
      message: aborted
        ? 'The smart assistant took too long to read the sheet — the offline checklist is ready.'
        : 'The smart assistant could not be reached — the offline checklist is ready.',
    };
  } finally {
    window.clearTimeout(timer);
  }

  if (status === 403) return { status: 'denied', message: payload.message ?? 'Paper checking is not available for your account.' };

  const rateLimited = status === 429 || payload.error === 'rate_limited';
  if (rateLimited) {
    return { status: 'fallback', message: payload.message ?? 'The smart assistant has reached its limit — the offline checklist is ready.' };
  }
  if (ok && payload.check !== undefined) {
    return { status: 'ok', items: sanitiseChecked(payload.check, params.key) };
  }
  return {
    status: 'fallback',
    message: payload.message ?? 'The smart assistant could not read the sheet — the offline checklist is ready.',
  };
}

const STATUSES: CheckedItem['status'][] = ['correct', 'partial', 'wrong', 'manual'];

function sanitiseChecked(raw: unknown, key: AnswerKeyItem[]): CheckedItem[] {
  if (!Array.isArray(raw)) return [];
  const maxOf = (qNo: number, fallback: number) => {
    const item = key.find((entry) => entry.q_no === qNo);
    return item && item.max_marks > 0 ? item.max_marks : Math.max(fallback, 1);
  };
  return raw.slice(0, 60).map((entry, index): CheckedItem => {
    const row = (entry ?? {}) as Record<string, unknown>;
    const qNo = Number(row.q_no ?? row.question ?? index + 1);
    const status = STATUSES.includes(row.status as CheckedItem['status'])
      ? (row.status as CheckedItem['status'])
      : 'manual';
    const marks = Number(row.marks_obtained ?? row.marks);
    const max = maxOf(qNo, Number(row.max_marks) || 1);
    return {
      q_no: Number.isFinite(qNo) ? qNo : index + 1,
      qtype: row.qtype === 'mcq' || row.qtype === 'long' ? row.qtype : 'short',
      student_answer: typeof row.student_answer === 'string' ? row.student_answer.slice(0, 300) : '',
      status,
      marks_obtained: Number.isFinite(marks) ? Math.min(Math.max(marks, 0), max) : 0,
      max_marks: max,
      remark: typeof row.remark === 'string' ? row.remark.slice(0, 200) : '',
    };
  });
}

// ---------------------------------------------------------------------------
// Built-in offline grading: MCQs auto-score, subjective answers get 1-tap marks
// ---------------------------------------------------------------------------

export function offlineGrade(key: AnswerKeyItem[], writtenAnswers: Record<number, string>): CheckedItem[] {
  return key.map((item) => {
    if (item.qtype !== 'mcq') {
      return {
        q_no: item.q_no,
        qtype: item.qtype,
        student_answer: writtenAnswers[item.q_no] ?? '',
        status: 'manual' as const,
        marks_obtained: 0,
        max_marks: item.max_marks,
        remark: 'Mark by hand',
      };
    }
    const written = (writtenAnswers[item.q_no] ?? '').trim();
    // The student's option letter is matched against the key, which usually reads like
    // "B) Photosynthesis" or just "B". Empty means not attempted.
    const letterOf = (value: string) => {
      const match = value.match(/^\s*([A-Ea-e])\b/);
      return match ? match[1].toUpperCase() : value.toUpperCase();
    };
    const correct = item.answer.trim();
    const same = written !== '' && (letterOf(written) === letterOf(correct) || written === correct);
    return {
      q_no: item.q_no,
      qtype: item.qtype,
      student_answer: written,
      status: same ? ('correct' as const) : ('wrong' as const),
      marks_obtained: same ? item.max_marks : 0,
      max_marks: item.max_marks,
      remark: same ? 'Correct option' : correct ? `Key: ${correct}` : 'Not matched',
    };
  });
}

export const totalOf = (items: CheckedItem[]) =>
  items.reduce((sum, item) => sum + (Number.isFinite(item.marks_obtained) ? item.marks_obtained : 0), 0);

export const maxOf = (items: CheckedItem[]) =>
  items.reduce((sum, item) => sum + (Number.isFinite(item.max_marks) ? item.max_marks : 0), 0);

// ---------------------------------------------------------------------------
// Saved check results
// ---------------------------------------------------------------------------

export type SavedCheck = {
  id: string;
  paper_id: string;
  student_id: string;
  class_name: string;
  check_ref: string;
  mode: 'ai' | 'offline';
  total_score: number;
  total_max: number;
  results: CheckedItem[];
  checked_by_name: string;
  checked_by_role: string;
  created_at: string;
};

export async function saveCheckResult(params: {
  paperId: string;
  studentId: string;
  className: string;
  mode: 'ai' | 'offline';
  totalScore: number;
  totalMax: number;
  results: CheckedItem[];
  checkedByName: string;
  checkedByRole: string;
}): Promise<{ ref: string | null; error: string | null }> {
  const checkRef = `CHK-${new Date().toISOString().slice(0, 10).replace(/-/g, '')}-${Math.random().toString(36).slice(2, 6).toUpperCase()}`;
  const { data, error } = await supabase
    .from('school_paper_check_results')
    .insert({
      paper_id: params.paperId,
      student_id: params.studentId,
      class_name: params.className,
      check_ref: checkRef,
      mode: params.mode,
      total_score: params.totalScore,
      total_max: params.totalMax,
      results: params.results,
      checked_by_name: params.checkedByName,
      checked_by_role: params.checkedByRole,
    })
    .select('check_ref')
    .maybeSingle();
  if (error) return { ref: null, error: error.message };
  return { ref: (data as { check_ref: string } | null)?.check_ref ?? checkRef, error: null };
}

export async function fetchChecksForStudent(studentId: string): Promise<{ checks: SavedCheck[]; error: string | null }> {
  const { data, error } = await supabase
    .from('school_paper_check_results')
    .select('*')
    .eq('student_id', studentId)
    .order('created_at', { ascending: false })
    .limit(20);
  if (error) return { checks: [], error: error.message };
  return { checks: (data ?? []) as unknown as SavedCheck[], error: null };
}

// ---------------------------------------------------------------------------
// Saving the total into the Examination module (same store the marks screen uses)
// ---------------------------------------------------------------------------

export async function saveMarksToExam(params: {
  examTypeId: string;
  subjectId: string;
  studentId: string;
  className: string;
  obtained: number;
  sessionId: string | null;
}): Promise<{ error: string | null }> {
  const { error } = await supabase.rpc('checkpaper_save_exam_marks', {
    p_exam_type_id: params.examTypeId,
    p_subject_id: params.subjectId,
    p_student_id: params.studentId,
    p_class_name: params.className,
    p_obtained: params.obtained,
    p_session_id: params.sessionId,
  });
  return { error: error?.message ?? null };
}
