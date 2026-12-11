import { supabase } from '@/lib/supabase';

export type ParentMessageCategory = 'suggestion' | 'complaint' | 'leave_request';
export type ParentMessageStatus = 'new' | 'read' | 'replied';

export type ParentPrincipalMessage = {
  id: string;
  student_id: string | null;
  sender_name: string;
  sender_user_id: string | null;
  category: ParentMessageCategory;
  message_body: string;
  status: ParentMessageStatus;
  admin_reply: string | null;
  replied_at: string | null;
  replied_by: string | null;
  created_at: string;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export const CATEGORY_LABELS: Record<ParentMessageCategory, string> = {
  suggestion: 'Suggestion',
  complaint: 'Complaint',
  leave_request: 'Leave Request',
};

export async function fetchParentMessages(): Promise<{ messages: ParentPrincipalMessage[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('parent_principal_messages')
      .select('id, student_id, sender_name, sender_user_id, category, message_body, status, admin_reply, replied_at, replied_by, created_at')
      .order('created_at', { ascending: false });
    if (error) return { messages: [], error: UNREACHABLE };
    return { messages: (data ?? []) as ParentPrincipalMessage[], error: null };
  } catch {
    return { messages: [], error: UNREACHABLE };
  }
}

export async function sendParentMessage(input: {
  student_id?: string | null;
  sender_name: string;
  category: ParentMessageCategory;
  message_body: string;
}): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('parent_principal_messages')
      .insert({
        student_id: input.student_id ?? null,
        sender_name: input.sender_name,
        category: input.category,
        message_body: input.message_body,
      });
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function updateParentMessageStatus(id: string, status: ParentMessageStatus): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('parent_principal_messages')
      .update({ status })
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function replyParentMessage(id: string, reply: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('parent_principal_messages')
      .update({
        status: 'replied',
        admin_reply: reply,
        replied_at: new Date().toISOString(),
        replied_by: (await supabase.auth.getUser()).data.user?.id ?? null,
      })
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}
