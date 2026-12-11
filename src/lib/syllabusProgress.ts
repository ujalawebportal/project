import { supabase } from '@/lib/supabase';

export type SyllabusProgress = {
  id: string;
  class_name: string;
  section_name: string | null;
  subject_name: string;
  completion_percentage: number;
  current_topic: string | null;
  updated_by: string | null;
  updated_by_name: string | null;
  updated_at: string;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export async function fetchSyllabusProgress(): Promise<{ items: SyllabusProgress[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_syllabus_progress')
      .select('id, class_name, section_name, subject_name, completion_percentage, current_topic, updated_by, updated_by_name, updated_at')
      .order('class_name')
      .order('section_name')
      .order('subject_name');
    if (error) return { items: [], error: UNREACHABLE };
    return { items: (data ?? []) as SyllabusProgress[], error: null };
  } catch {
    return { items: [], error: UNREACHABLE };
  }
}

export async function upsertSyllabusProgress(input: {
  class_name: string;
  section_name: string | null;
  subject_name: string;
  completion_percentage: number;
  current_topic: string | null;
  updated_by: string | null;
  updated_by_name: string | null;
}): Promise<{ error: string | null }> {
  try {
    const existing = await supabase
      .from('school_syllabus_progress')
      .select('id')
      .eq('class_name', input.class_name)
      .eq('subject_name', input.subject_name);
    if (existing.error) return { error: UNREACHABLE };

    const rows = (existing.data ?? []) as { id: string; section_name: string | null }[];
    const match = rows.find((r) => (r.section_name ?? '') === (input.section_name ?? ''));

    if (match) {
      const { error } = await supabase
        .from('school_syllabus_progress')
        .update({
          completion_percentage: input.completion_percentage,
          current_topic: input.current_topic,
          updated_by: input.updated_by,
          updated_by_name: input.updated_by_name,
          updated_at: new Date().toISOString(),
        })
        .eq('id', match.id);
      if (error) return { error: error.message || UNREACHABLE };
    } else {
      const { error } = await supabase
        .from('school_syllabus_progress')
        .insert({
          class_name: input.class_name,
          section_name: input.section_name,
          subject_name: input.subject_name,
          completion_percentage: input.completion_percentage,
          current_topic: input.current_topic,
          updated_by: input.updated_by,
          updated_by_name: input.updated_by_name,
        });
      if (error) return { error: error.message || UNREACHABLE };
    }
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}
