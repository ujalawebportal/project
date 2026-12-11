import { supabase } from '@/lib/supabase';
import type { Paper } from '@/lib/quizPaper';
import { buildAnswerKey, type AnswerKeyItem } from '@/lib/paperChecking';
import type { UserRole } from '@/lib/auth';

// The Paper Vault: generated question papers kept in the database, with the seal /
// release workflow that keeps a confidential paper away from the person who wrote it
// once it has been submitted to the Principal.

export type PaperStatus = 'draft' | 'sealed' | 'released';

export type SavedPaper = {
  id: string;
  title: string;
  subject: string;
  class_name: string;
  time_allowed: string;
  total_marks: string;
  instructions: string[];
  sections: Paper['sections'];
  answer_key: AnswerKeyItem[] | null;
  status: PaperStatus;
  created_by: string;
  created_by_name: string;
  created_by_role: string;
  sealed_at: string | null;
  sealed_by_name: string | null;
  released_at: string | null;
  released_by_name: string | null;
  created_at: string;
  updated_at: string;
};

export type PaperAuditEntry = {
  id: string;
  paper_id: string | null;
  action: string;
  detail: string;
  actor_name: string;
  actor_role: string;
  created_at: string;
};

export const isVaultAdmin = (role: UserRole | undefined) => role === 'admin';

// A teacher works only with its own papers, and never sees a sealed one again.
export const canSeal = (role: UserRole | undefined) => role === 'admin' || role === 'teacher';

function toPaper(row: Omit<SavedPaper, 'id' | 'status' | 'answer_key' | 'created_by' | 'created_by_name' | 'created_by_role' | 'sealed_at' | 'sealed_by_name' | 'released_at' | 'released_by_name' | 'created_at' | 'updated_at'>): Paper {
  return {
    title: row.title,
    subject: row.subject,
    className: row.class_name,
    timeAllowed: row.time_allowed,
    totalMarks: row.total_marks,
    instructions: row.instructions,
    sections: row.sections,
  };
}

export function savedToPaper(row: SavedPaper): Paper {
  return toPaper(row);
}

export async function savePaper(paper: Paper, user: { id: string; full_name: string; role: string }): Promise<{ id: string | null; error: string | null }> {
  const { data, error } = await supabase
    .from('school_question_papers')
    .insert({
      title: paper.title || 'Question paper',
      subject: paper.subject,
      class_name: paper.className,
      time_allowed: paper.timeAllowed,
      total_marks: paper.totalMarks,
      instructions: paper.instructions,
      sections: paper.sections,
      // A structured answer key is stored with every saved paper so the AI & offline
      // paper checker can mark against it without re-reading the sections.
      answer_key: buildAnswerKey(paper.sections),
      created_by: user.id,
      created_by_name: user.full_name,
      created_by_role: user.role,
      status: 'draft',
    })
    .select('id')
    .maybeSingle();
  if (error) return { id: null, error: error.message };
  void supabase.rpc('papervault_log', { p_paper_id: data?.id ?? null, p_action: 'create', p_detail: 'Paper saved to the vault' });
  return { id: data?.id ?? null, error: null };
}

export async function fetchSavedPapers(role: UserRole, userId: string): Promise<{ papers: SavedPaper[]; error: string | null }> {
  let query = supabase
    .from('school_question_papers')
    .select('*')
    .order('updated_at', { ascending: false });
  if (role !== 'admin') query = query.eq('created_by', userId);
  const { data, error } = await query;
  if (error) return { papers: [], error: error.message };
  return { papers: (data ?? []) as SavedPaper[], error: null };
}

export async function updatePaper(id: string, paper: Paper): Promise<{ error: string | null }> {
  const { error } = await supabase.rpc('papervault_update_paper', {
    p_id: id,
    p_title: paper.title || 'Question paper',
    p_subject: paper.subject,
    p_class_name: paper.className,
    p_time_allowed: paper.timeAllowed,
    p_total_marks: paper.totalMarks,
    p_instructions: paper.instructions,
    p_sections: paper.sections,
  });
  if (error) return { error: error.message ?? null };
  // The questions may have changed, so the stored answer key is rebuilt from the same
  // sections the paper was saved with.
  const key = await supabase.rpc('papervault_update_answer_key', { p_id: id, p_answer_key: buildAnswerKey(paper.sections) });
  return { error: key.error?.message ?? null };
}

export async function sealPaper(id: string): Promise<{ error: string | null }> {
  const { error } = await supabase.rpc('papervault_seal_paper', { p_id: id });
  return { error: error?.message ?? null };
}

export async function releasePaper(id: string): Promise<{ error: string | null }> {
  const { error } = await supabase.rpc('papervault_release_paper', { p_id: id });
  return { error: error?.message ?? null };
}

export async function deletePaper(id: string): Promise<{ error: string | null }> {
  const { error } = await supabase.rpc('papervault_delete_paper', { p_id: id });
  return { error: error?.message ?? null };
}

export async function fetchPaperAudit(): Promise<{ entries: PaperAuditEntry[]; error: string | null }> {
  const { data, error } = await supabase
    .from('school_paper_audit_log')
    .select('id, paper_id, action, detail, actor_name, actor_role, created_at')
    .order('created_at', { ascending: false })
    .limit(200);
  if (error) return { entries: [], error: error.message };
  return { entries: (data ?? []) as PaperAuditEntry[], error: null };
}

// The footer watermark stamped on every printed copy.
export function paperWatermark(role: string, name: string): string {
  const printed = new Date().toLocaleString();
  return `Confidential — Printed by ${role || 'Staff'}${name ? ` ${name}` : ''} on ${printed}`;
}
