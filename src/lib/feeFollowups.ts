import { supabase } from '@/lib/supabase';

// The outcome of a follow-up call. The stored values are the short codes the database
// constrains; the labels are what the office reads.
export type FollowUpOutcome = 'promised' | 'whatsapp' | 'no_answer' | 'switched_off' | 'dispute';

export const FOLLOWUP_OUTCOMES: { value: FollowUpOutcome; label: string; short: string }[] = [
  { value: 'promised', label: 'Answered — Promised Date', short: 'Promised a date' },
  { value: 'whatsapp', label: 'WhatsApp Reminder Sent', short: 'WhatsApp sent' },
  { value: 'no_answer', label: 'No Answer / Busy', short: 'No answer' },
  { value: 'switched_off', label: 'Number Switched Off', short: 'Switched off' },
  { value: 'dispute', label: 'Fee Dispute / Requested Concession', short: 'Dispute / concession' },
];

export const outcomeLabel = (outcome: string) =>
  FOLLOWUP_OUTCOMES.find((entry) => entry.value === outcome)?.label ?? outcome;

export const outcomeShortLabel = (outcome: string) =>
  FOLLOWUP_OUTCOMES.find((entry) => entry.value === outcome)?.short ?? outcome;

export type FeeFollowUp = {
  id: string;
  student_id: string;
  student_name: string;
  class_name: string;
  section_name: string;
  due_amount: number;
  outcome: FollowUpOutcome;
  promised_date: string | null;
  remarks: string;
  voice_url: string | null;
  voice_name: string | null;
  voice_seconds: number | null;
  screenshot_url: string | null;
  screenshot_name: string | null;
  logged_by: string | null;
  logged_by_name: string;
  logged_at: string;
  created_at: string;
};

// The columns a caller may read. The stamping columns (logged_at, logged_by, and the
// copied student details) are filled by the database, never by the browser.
const FOLLOWUP_COLUMNS =
  'id, student_id, student_name, class_name, section_name, due_amount, outcome, promised_date, remarks, voice_url, voice_name, voice_seconds, screenshot_url, screenshot_name, logged_by, logged_by_name, logged_at, created_at';

export type FollowUpLatest = {
  student_id: string;
  outcome: FollowUpOutcome;
  promised_date: string | null;
  logged_at: string;
  logged_by_name: string;
};

export type FollowUpDraft = {
  studentId: string;
  outcome: FollowUpOutcome;
  promisedDate: string;
  remarks: string;
  voiceUrl: string | null;
  voiceName: string | null;
  voiceSeconds: number | null;
  screenshotUrl: string | null;
  screenshotName: string | null;
};

export const MAX_VOICE_BYTES = 20 * 1024 * 1024;
export const MAX_SHOT_BYTES = 12 * 1024 * 1024;

// How many days before a promise is treated as at risk, so the badge warns early rather
// than only on the day the money was due.
export const PROMISE_GRACE_DAYS = 0;

export function readFileAsDataUrl(file: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result ?? ''));
    reader.onerror = () => reject(new Error('The file could not be read.'));
    reader.readAsDataURL(file);
  });
}

// A screenshot is shrunk before it is stored, the same way a student photo is, so a
// full-resolution phone screenshot does not fill the record.
export async function prepareScreenshot(file: File): Promise<{ url: string; error: string | null }> {
  if (!file.type.startsWith('image/')) return { url: '', error: 'Choose a screenshot image (PNG or JPEG).' };
  if (file.size > MAX_SHOT_BYTES) return { url: '', error: 'That image is over 12 MB. Please choose a smaller screenshot.' };
  try {
    const bitmap = await createImageBitmap(file);
    try {
      const edge = 1600;
      const scale = Math.min(1, edge / Math.max(bitmap.width, bitmap.height));
      const width = Math.max(1, Math.round(bitmap.width * scale));
      const height = Math.max(1, Math.round(bitmap.height * scale));
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const context = canvas.getContext('2d');
      if (!context) throw new Error('Canvas unavailable');
      context.drawImage(bitmap, 0, 0, width, height);
      return { url: canvas.toDataURL('image/jpeg', 0.85), error: null };
    } finally {
      bitmap.close();
    }
  } catch {
    return { url: '', error: 'That screenshot could not be prepared. Please try another image.' };
  }
}

// An audio file is stored whole. It cannot be re-encoded in the browser, so only a size
// limit keeps one recording from filling the record.
export async function prepareAudio(file: File): Promise<{ url: string; seconds: number | null; error: string | null }> {
  const looksAudio = file.type.startsWith('audio/') || /\.(mp3|m4a|aac|wav|ogg|oga|opus|webm|amr|3gp)$/i.test(file.name);
  if (!looksAudio) return { url: '', seconds: null, error: 'Choose an audio file — a call recording or a voice note.' };
  if (file.size > MAX_VOICE_BYTES) return { url: '', seconds: null, error: 'That audio file is over 20 MB. Please choose a shorter recording.' };
  try {
    return { url: await readFileAsDataUrl(file), seconds: null, error: null };
  } catch {
    return { url: '', seconds: null, error: 'That audio file could not be read. Please try another one.' };
  }
}

// The badge shown on a defaulters row, derived from the latest follow-up and whether the
// promised money has since arrived.
export type FollowUpState = 'never' | 'logged' | 'overdue';

export type FollowUpStatus = {
  state: FollowUpState;
  label: string;
  latest: FollowUpLatest | null;
  // True when the promised date has passed and the dues are still outstanding.
  overdue: boolean;
};

// A promise is only "overdue" when the money is still owing: once a payment clears the
// balance, the row disappears from the defaulters list entirely, so a paid promise never
// shows as a broken one.
export function followUpStatus(latest: FollowUpLatest | null, today: string): FollowUpStatus {
  if (!latest) return { state: 'never', label: 'Never Contacted', latest: null, overdue: false };
  const promised = latest.outcome === 'promised' ? latest.promised_date : null;
  if (promised && promised < today) {
    return { state: 'overdue', label: 'Promise Overdue', latest, overdue: true };
  }
  return { state: 'logged', label: 'Follow-Up Logged', latest, overdue: false };
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

// The latest follow-up for every student, so a list of defaulters can be badged without
// one query per row.
export async function fetchLatestFollowUps(): Promise<{ latest: Record<string, FollowUpLatest>; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_fee_followup_latest')
      .select('student_id, outcome, promised_date, logged_at, logged_by_name');
    if (error) return { latest: {}, error: error.message };
    const map: Record<string, FollowUpLatest> = {};
    for (const row of (data ?? []) as FollowUpLatest[]) map[row.student_id] = row;
    return { latest: map, error: null };
  } catch {
    return { latest: {}, error: 'The follow-up history could not be loaded.' };
  }
}

// The complete call history for one student, newest first.
export async function fetchFollowUpHistory(studentId: string): Promise<{ entries: FeeFollowUp[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_fee_followups')
      .select(FOLLOWUP_COLUMNS)
      .eq('student_id', studentId)
      .order('logged_at', { ascending: false })
      .limit(200);
    if (error) return { entries: [], error: error.message };
    return { entries: (data ?? []) as FeeFollowUp[], error: null };
  } catch {
    return { entries: [], error: 'That student’s call history could not be loaded.' };
  }
}

// Every follow-up in a window, used by the administrator's recovery audit.
export async function fetchFollowUpsSince(sinceIso: string): Promise<{ entries: FeeFollowUp[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_fee_followups')
      .select(FOLLOWUP_COLUMNS)
      .gte('logged_at', sinceIso)
      .order('logged_at', { ascending: false })
      .limit(2000);
    if (error) return { entries: [], error: error.message };
    return { entries: (data ?? []) as FeeFollowUp[], error: null };
  } catch {
    return { entries: [], error: 'The call audit could not be loaded.' };
  }
}

export async function fetchFollowUpsOn(day: string): Promise<{ entries: FeeFollowUp[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_fee_followups')
      .select(FOLLOWUP_COLUMNS)
      .gte('logged_at', `${day}T00:00:00`)
      .lte('logged_at', `${day}T23:59:59.999`)
      .order('logged_at', { ascending: false })
      .limit(500);
    if (error) return { entries: [], error: error.message };
    return { entries: (data ?? []) as FeeFollowUp[], error: null };
  } catch {
    return { entries: [], error: 'Today’s calls could not be loaded.' };
  }
}

// ---------------------------------------------------------------------------
// Writes
// ---------------------------------------------------------------------------

// Only the columns the caller legitimately supplies are sent. The date, the time, the
// logged-in name and the student's details are stamped by the database, so a backdated
// entry is impossible.
export async function logFeeFollowUp(draft: FollowUpDraft): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.from('school_fee_followups').insert({
      student_id: draft.studentId,
      outcome: draft.outcome,
      promised_date: draft.outcome === 'promised' ? (draft.promisedDate || null) : null,
      remarks: draft.remarks.trim(),
      voice_url: draft.voiceUrl,
      voice_name: draft.voiceName,
      voice_seconds: draft.voiceSeconds,
      screenshot_url: draft.screenshotUrl,
      screenshot_name: draft.screenshotName,
    });
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'The follow-up could not be saved. Check your connection and try again.' };
  }
}

export async function deleteFeeFollowUp(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.from('school_fee_followups').delete().eq('id', id);
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'The follow-up could not be removed.' };
  }
}

// ---------------------------------------------------------------------------
// Recovery audit
// ---------------------------------------------------------------------------

export type RecoveryRow = {
  studentId: string;
  studentName: string;
  className: string;
  sectionName: string;
  due: number;
  lastFollowUp: FeeFollowUp | null;
  calls: number;
  recovered: number;
  recoveredAfterFollowUp: boolean;
};

export type RecoverySummary = {
  highDues: { count: number; total: number };
  callsToday: number;
  promisesDue: number;
  promisesOverdue: number;
  neverContacted: number;
  recoveredTotal: number;
  recoveredFromContacted: number;
  rows: RecoveryRow[];
};

export type PaymentLike = { student_id: string; amount: number; payment_date: string; voided?: boolean };

// Builds the administrator's recovery picture from the follow-up log, the outstanding
// balances and the payments that have come in since. "Recovered after follow-up" counts
// money that arrived on or after the day a student was first contacted, which is the only
// honest way to attribute a payment to a call.
export function buildRecoverySummary(
  students: { id: string; full_name: string; class_name: string; section_name: string; fee_balance: number }[],
  followUps: FeeFollowUp[],
  payments: PaymentLike[],
  today: string,
  highDueFloor = 10000,
): RecoverySummary {
  const byStudent = new Map<string, FeeFollowUp[]>();
  for (const entry of followUps) {
    const list = byStudent.get(entry.student_id);
    if (list) list.push(entry); else byStudent.set(entry.student_id, [entry]);
  }
  for (const list of byStudent.values()) list.sort((a, b) => b.logged_at.localeCompare(a.logged_at));

  const livePayments = payments.filter((payment) => !payment.voided);

  const rows: RecoveryRow[] = students.map((student) => {
    const calls = byStudent.get(student.id) ?? [];
    const first = calls.length ? calls[calls.length - 1] : null;
    const since = first ? first.logged_at.slice(0, 10) : null;
    const recovered = since
      ? livePayments
          .filter((payment) => payment.student_id === student.id && payment.payment_date >= since)
          .reduce((total, payment) => total + Number(payment.amount), 0)
      : 0;
    return {
      studentId: student.id,
      studentName: student.full_name,
      className: student.class_name,
      sectionName: student.section_name,
      due: Math.max(0, Number(student.fee_balance ?? 0)),
      lastFollowUp: calls[0] ?? null,
      calls: calls.length,
      recovered,
      recoveredAfterFollowUp: recovered > 0,
    };
  }).sort((a, b) => b.due - a.due);

  const highDue = rows.filter((row) => row.due >= highDueFloor);
  const promisesDue = followUps.filter((entry) => entry.outcome === 'promised' && entry.promised_date === today).length;
  const promisesOverdue = followUps
    .filter((entry) => entry.outcome === 'promised' && entry.promised_date && entry.promised_date < today)
    .length;
  const neverContacted = rows.filter((row) => row.calls === 0).length;
  const callsToday = followUps.filter((entry) => entry.logged_at.slice(0, 10) === today).length;
  const recoveredFromContacted = rows
    .filter((row) => row.calls > 0)
    .reduce((total, row) => total + row.recovered, 0);

  return {
    highDues: { count: highDue.length, total: highDue.reduce((total, row) => total + row.due, 0) },
    callsToday,
    promisesDue,
    promisesOverdue,
    neverContacted,
    recoveredTotal: rows.reduce((total, row) => total + row.recovered, 0),
    recoveredFromContacted,
    rows,
  };
}
