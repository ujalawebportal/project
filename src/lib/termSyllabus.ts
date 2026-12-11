import { supabase } from '@/lib/supabase';
import { askGemini } from '@/lib/assistantGemini';

export type TermKey = 'first' | 'second' | 'final';

export type TermSyllabus = {
  id: string;
  class_name: string;
  subject_name: string;
  terms: Record<TermKey, string[]>;
  source_note: string;
  created_by_name: string;
  created_at: string;
  updated_at: string;
};

export const TERM_LABELS: Record<TermKey, string> = {
  first: '1st Term',
  second: '2nd Term',
  final: 'Final Term',
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export async function fetchTermSyllabi(): Promise<{ syllabi: TermSyllabus[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_term_syllabi')
      .select('id, class_name, subject_name, terms, source_note, created_by_name, created_at, updated_at')
      .order('class_name')
      .order('subject_name')
      .limit(500);
    if (error) return { syllabi: [], error: UNREACHABLE };
    const syllabi = ((data ?? []) as TermSyllabus[]).map((row) => ({
      ...row,
      terms: {
        first: Array.isArray(row.terms?.first) ? row.terms.first : [],
        second: Array.isArray(row.terms?.second) ? row.terms.second : [],
        final: Array.isArray(row.terms?.final) ? row.terms.final : [],
      },
    }));
    return { syllabi, error: null };
  } catch {
    return { syllabi: [], error: UNREACHABLE };
  }
}

export async function saveTermSyllabus(input: {
  className: string;
  subjectName: string;
  terms: Record<TermKey, string[]>;
  sourceNote: string;
}): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('term_syllabus_save', {
      p_class_name: input.className,
      p_subject_name: input.subjectName,
      p_terms: input.terms,
      p_source_note: input.sourceNote,
    });
    return { error: error?.message ?? null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function deleteTermSyllabus(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('term_syllabus_delete', { p_id: id });
    return { error: error?.message ?? null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export type ExtractionOutcome =
  | { status: 'ok'; chapters: string[] }
  | { status: 'error'; message: string };

// Reads a photo of a textbook's index page (or a pasted chapter list) through the
// School Assistant's image/OCR engine and hands back the chapter titles in book order.
// The role is sent so the server-side assistant rules see a staff member asking.
export async function extractChaptersFromIndex(params: {
  image?: { mimeType: string; base64: string };
  pastedList?: string;
  role: string;
}): Promise<ExtractionOutcome> {
  const instruction = params.pastedList?.trim()
    ? `Here is the index / table of contents of a school textbook, possibly imperfectly typed:\n${params.pastedList.trim()}\n\nList every chapter or unit title in book order.`
    : 'Read the attached photo of the textbook\'s index / table of contents page. List every chapter or unit title exactly as written, in book order.';

  const outcome = await askGemini({
    question: `${instruction}\n\nReturn the answer as the table payload: columns ["#", "Chapter / Unit"], one row per chapter, nothing else in notes.`,
    role: params.role as Parameters<typeof askGemini>[0]['role'],
    today: new Date().toISOString().slice(0, 10),
    context: null,
    image: params.image,
  });

  if (outcome.status !== 'ok') {
    return { status: 'error', message: outcome.message };
  }

  // The reply is the assistant's structured payload; the chapters hide in its table.
  const reply = outcome.reply as { table?: { columns?: string[]; rows?: string[][] }; notes?: string[]; list?: { title: string }[] } | null;
  if (reply && Array.isArray(reply.table?.rows) && reply.table.rows.length > 0) {
    const chapters = reply.table.rows
      .map((row) => {
        const cells = Array.isArray(row) ? row : [];
        const last = cells.length > 1 ? cells[cells.length - 1] : cells[0];
        return String(last ?? '').replace(/^\s*\d+[\).:]?\s*/, '').trim();
      })
      .filter((title) => title.length > 0);
    if (chapters.length > 0) return { status: 'ok', chapters };
  }
  if (reply && Array.isArray(reply.list) && reply.list.length > 0) {
    const chapters = reply.list.map((item) => String(item.title ?? '').trim()).filter(Boolean);
    if (chapters.length > 0) return { status: 'ok', chapters };
  }
  if (reply && Array.isArray(reply.notes) && reply.notes.length > 0) {
    const chapters = reply.notes.map((note) => String(note ?? '').trim()).filter(Boolean);
    if (chapters.length > 0) return { status: 'ok', chapters };
  }
  return { status: 'error', message: 'No chapters could be read from that page. Try a clearer photo or type the list instead.' };
}

// Even splits the chapter list across the three terms: 1st and 2nd take the floor
// share, Final Term takes whatever remains (so a 10-chapter book splits 3-3-4).
export function splitAcrossTerms(chapters: string[]): Record<TermKey, string[]> {
  const total = chapters.length;
  const perTerm = Math.floor(total / 3);
  const firstEnd = perTerm;
  const secondEnd = total >= 3 ? perTerm * 2 : total;
  return {
    first: chapters.slice(0, firstEnd),
    second: chapters.slice(firstEnd, secondEnd),
    final: chapters.slice(secondEnd),
  };
}
