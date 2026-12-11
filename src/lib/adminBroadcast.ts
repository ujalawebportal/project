import { supabase } from '@/lib/supabase';
import type { UserRole } from '@/lib/auth';

export type BroadcastPriority = 'normal' | 'urgent';

export type BroadcastMessage = {
  id: string;
  title: string;
  body: string;
  priority: BroadcastPriority;
  target_roles: string[];
  posted_by: string;
  posted_by_name: string;
  created_at: string;
  deleted_at: string | null;
  expires_at: string | null;
  image_url: string | null;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export const BROADCAST_TARGET_ROLES: { value: string; label: string }[] = [
  { value: 'accountant', label: 'Accountant' },
  { value: 'office_assistant', label: 'Office Assistant' },
  { value: 'teacher', label: 'Teacher' },
  { value: 'student_parent', label: 'Student / Parent' },
];

export type BroadcastInput = {
  title: string;
  body: string;
  priority: BroadcastPriority;
  target_roles: string[];
  image_url?: string | null;
};

export async function fetchActiveBroadcasts(role: string): Promise<{ messages: BroadcastMessage[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('admin_broadcast_messages')
      .select('id, title, body, priority, target_roles, posted_by_name, created_at, image_url')
      .is('deleted_at', null)
      .order('created_at', { ascending: false })
      .limit(20);
    if (error) return { messages: [], error: UNREACHABLE };
    const all = (data ?? []) as BroadcastMessage[];
    return { messages: all.filter((m) => m.target_roles.includes(role)), error: null };
  } catch {
    return { messages: [], error: UNREACHABLE };
  }
}

export async function fetchAllBroadcasts(): Promise<{ messages: BroadcastMessage[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('admin_broadcast_messages')
      .select('id, title, body, priority, target_roles, posted_by_name, created_at, deleted_at, expires_at, image_url')
      .is('deleted_at', null)
      .order('created_at', { ascending: false });
    if (error) return { messages: [], error: UNREACHABLE };
    return { messages: (data ?? []) as BroadcastMessage[], error: null };
  } catch {
    return { messages: [], error: UNREACHABLE };
  }
}

export async function createBroadcast(input: BroadcastInput, postedById: string, postedByName: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('admin_broadcast_messages')
      .insert({
        title: input.title,
        body: input.body,
        priority: input.priority,
        target_roles: input.target_roles,
        posted_by: postedById,
        posted_by_name: postedByName,
        image_url: input.image_url ?? null,
      });
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

const safeBroadcastImageName = (name: string) => name.replace(/[^a-zA-Z0-9._-]+/g, '-').slice(-80) || 'broadcast';

export async function uploadBroadcastImage(
  file: File,
): Promise<{ url: string; error: string | null }> {
  if (!file.type.startsWith('image/')) {
    return { url: '', error: 'Please choose an image file (PNG, JPEG or WebP).' };
  }
  try {
    const { data: session } = await supabase.auth.getUser();
    const userId = session.user?.id;
    if (!userId) return { url: '', error: 'Your session has ended. Sign in again to upload an image.' };

    const path = `${userId}/broadcast-${Date.now()}-${safeBroadcastImageName(file.name)}`;
    const { error } = await supabase.storage
      .from('whatsapp-attachments')
      .upload(path, file, { contentType: file.type, upsert: false });
    if (error) return { url: '', error: 'The image could not be uploaded. Please try again.' };

    const { data: signed, error: signError } = await supabase.storage
      .from('whatsapp-attachments')
      .createSignedUrl(path, 60 * 60 * 24 * 365);
    if (signError || !signed?.signedUrl) {
      return { url: '', error: 'The image uploaded but its link could not be created.' };
    }
    return { url: signed.signedUrl, error: null };
  } catch {
    return { url: '', error: 'The image could not be uploaded. Check your connection and try again.' };
  }
}

export async function deleteBroadcast(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('admin_broadcast_messages')
      .update({ deleted_at: new Date().toISOString() })
      .eq('id', id);
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export function roleLabel(role: string): string {
  const map: Record<string, string> = {
    accountant: 'Accountant',
    office_assistant: 'Office Assistant',
    teacher: 'Teacher',
    student_parent: 'Student / Parent',
    parent: 'Parent',
    student: 'Student',
    admin: 'Admin',
    support_staff: 'Support Staff',
  };
  return map[role] ?? role;
}
