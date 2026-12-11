import { supabase } from '@/lib/supabase';

export type BookEntry = {
  id: string;
  class_name: string;
  subject_name: string;
  book_title: string;
  publisher: string | null;
  edition: string | null;
  created_at: string;
  updated_at: string;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export async function fetchBooklist(): Promise<{ books: BookEntry[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_booklist')
      .select('id, class_name, subject_name, book_title, publisher, edition, created_at, updated_at')
      .order('class_name')
      .order('subject_name')
      .order('book_title');
    if (error) return { books: [], error: UNREACHABLE };
    return { books: (data ?? []) as BookEntry[], error: null };
  } catch {
    return { books: [], error: UNREACHABLE };
  }
}

export async function addBookEntry(input: {
  class_name: string;
  subject_name: string;
  book_title: string;
  publisher?: string;
  edition?: string;
  created_by?: string | null;
}): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_booklist')
      .insert({
        class_name: input.class_name,
        subject_name: input.subject_name,
        book_title: input.book_title,
        publisher: input.publisher || null,
        edition: input.edition || null,
        created_by: input.created_by ?? null,
      });
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function updateBookEntry(id: string, input: {
  class_name: string;
  subject_name: string;
  book_title: string;
  publisher?: string;
  edition?: string;
}): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_booklist')
      .update({
        class_name: input.class_name,
        subject_name: input.subject_name,
        book_title: input.book_title,
        publisher: input.publisher || null,
        edition: input.edition || null,
        updated_at: new Date().toISOString(),
      })
      .eq('id', id);
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function deleteBookEntry(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_booklist')
      .delete()
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}
