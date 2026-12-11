import { supabase } from '@/lib/supabase';

export type StickyNoteColor = 'yellow' | 'blue' | 'pink' | 'green';

export type StickyNote = {
  id: string;
  user_id: string;
  content: string;
  color: StickyNoteColor;
  alarm_at: string | null;
  is_done: boolean;
  snoozed_until: string | null;
  created_at: string;
  updated_at: string;
};

export const STICKY_COLORS: { value: StickyNoteColor; label: string; ring: string; bg: string }[] = [
  { value: 'yellow', label: 'Yellow', ring: '#facc15', bg: 'rgba(250, 204, 21, 0.12)' },
  { value: 'blue', label: 'Blue', ring: '#60a5fa', bg: 'rgba(96, 165, 250, 0.12)' },
  { value: 'pink', label: 'Pink', ring: '#f472b6', bg: 'rgba(244, 114, 182, 0.12)' },
  { value: 'green', label: 'Green', ring: '#4ade80', bg: 'rgba(74, 222, 128, 0.12)' },
];

const COLUMNS = 'id, user_id, content, color, alarm_at, is_done, snoozed_until, created_at, updated_at';

export async function fetchStickyNotes(): Promise<{ notes: StickyNote[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_sticky_notes')
      .select(COLUMNS)
      .order('is_done', { ascending: true })
      .order('created_at', { ascending: false });
    if (error) return { notes: [], error: error.message };
    return { notes: (data ?? []) as StickyNote[], error: null };
  } catch (err) {
    return { notes: [], error: String(err) };
  }
}

export async function createStickyNote(draft: { content: string; color: StickyNoteColor; alarm_at: string | null }): Promise<{ note: StickyNote | null; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_sticky_notes')
      .insert({
        content: draft.content,
        color: draft.color,
        alarm_at: draft.alarm_at,
      })
      .select(COLUMNS)
      .maybeSingle();
    if (error) return { note: null, error: error.message };
    return { note: (data as StickyNote) ?? null, error: null };
  } catch (err) {
    return { note: null, error: String(err) };
  }
}

export async function updateStickyNote(id: string, patch: Partial<Pick<StickyNote, 'content' | 'color' | 'alarm_at' | 'is_done' | 'snoozed_until'>>): Promise<string | null> {
  try {
    const { error } = await supabase
      .from('school_sticky_notes')
      .update({ ...patch, updated_at: new Date().toISOString() })
      .eq('id', id);
    return error ? error.message : null;
  } catch (err) {
    return String(err);
  }
}

export async function deleteStickyNote(id: string): Promise<string | null> {
  try {
    const { error } = await supabase.from('school_sticky_notes').delete().eq('id', id);
    return error ? error.message : null;
  } catch (err) {
    return String(err);
  }
}
