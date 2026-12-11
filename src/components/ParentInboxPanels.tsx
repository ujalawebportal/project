import { useEffect, useState } from 'react';
import { CalendarCheck, Mail, Send, MessageCircle, CheckCheck, CornerUpLeft } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import {
  CATEGORY_LABELS,
  fetchParentMessages,
  replyParentMessage,
  sendParentMessage,
  updateParentMessageStatus,
  type ParentMessageCategory,
  type ParentPrincipalMessage,
} from '@/lib/parentInbox';
import { AdminAppointmentsPanel } from '@/components/PortalQuickActions';

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

// The portal-side submission box. A parent picks a category, writes a message, and it is
// routed straight to the administrator's private inbox. No other role sees these messages.
export function ParentMessageComposer({
  studentId,
  senderName,
  onToast,
}: {
  studentId: string | null;
  senderName: string;
  onToast: (message: string) => void;
}) {
  const [category, setCategory] = useState<ParentMessageCategory>('suggestion');
  const [body, setBody] = useState('');
  const [sending, setSending] = useState(false);

  const handleSend = async () => {
    if (!body.trim()) { onToast('Please write a message before sending.'); return; }
    setSending(true);
    const { error } = await sendParentMessage({
      student_id: studentId,
      sender_name: senderName,
      category,
      message_body: body.trim(),
    });
    setSending(false);
    if (error) { onToast(error); return; }
    setBody('');
    onToast('Your message has been sent to the Principal.');
  };

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Direct to the Principal</span>
          <h2>Message to Principal</h2>
          <p className="panel-subtitle">Send a suggestion, complaint or leave request directly to the school administration. Only the Principal sees your message.</p>
        </div>
        <Mail size={20} />
      </div>
      <div style={{ display: 'flex', flexDirection: 'column', gap: '14px', padding: '0 20px 20px' }}>
        <label className="form-field">
          <span className="form-label">Category</span>
          <select value={category} onChange={(e) => setCategory(e.target.value as ParentMessageCategory)}>
            <option value="suggestion">{CATEGORY_LABELS.suggestion}</option>
            <option value="complaint">{CATEGORY_LABELS.complaint}</option>
            <option value="leave_request">{CATEGORY_LABELS.leave_request}</option>
          </select>
        </label>
        <label className="form-field">
          <span className="form-label">Your message</span>
          <textarea value={body} onChange={(e) => setBody(e.target.value)} rows={4} maxLength={2000} placeholder="Write your message here…" />
        </label>
        <div>
          <button type="button" className="primary-button" disabled={sending} onClick={handleSend}>
            <Send size={16} /> {sending ? 'Sending…' : 'Send message'}
          </button>
        </div>
      </div>
    </section>
  );
}

// The admin-only inbox. Lists every message parents have sent, lets the admin mark them
// read/replied, and write a reply. Strictly hidden from every role except admin.
export function AdminParentInbox({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const [messages, setMessages] = useState<ParentPrincipalMessage[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [replyingTo, setReplyingTo] = useState<string | null>(null);
  const [replyText, setReplyText] = useState('');
  const [busy, setBusy] = useState(false);
  const [tab, setTab] = useState<'messages' | 'appointments'>('messages');

  const load = async () => {
    setLoading(true);
    const { messages: msgs, error: err } = await fetchParentMessages();
    setMessages(msgs);
    setError(err);
    setLoading(false);
  };

  useEffect(() => { void load(); }, []);

  const handleMarkRead = async (id: string) => {
    const { error } = await updateParentMessageStatus(id, 'read');
    if (error) { onToast(error); return; }
    void load();
  };

  const handleReply = async (id: string) => {
    if (!replyText.trim()) { onToast('Write a reply first.'); return; }
    setBusy(true);
    const { error } = await replyParentMessage(id, replyText.trim());
    setBusy(false);
    if (error) { onToast(error); return; }
    setReplyingTo(null);
    setReplyText('');
    onToast('Reply sent.');
    void load();
  };

  const newCount = messages.filter((m) => m.status === 'new').length;

  if (loading) return <section className="panel"><p className="empty-state">Loading inbox…</p></section>;

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Private — Admin only</span>
          <h2>Parent Inbox</h2>
          <p className="panel-subtitle">
            {newCount > 0 ? `${newCount} new message${newCount === 1 ? '' : 's'} from parents.` : 'All messages have been reviewed.'}
          </p>
        </div>
        <MessageCircle size={20} />
      </div>
      {error && <p className="dmc-warning">{error}</p>}
      <div className="inbox-tabs" style={{ display: 'flex', gap: '4px', padding: '0 20px', borderBottom: '1px solid var(--border)' }}>
        <button
          type="button"
          className={`inbox-tab${tab === 'messages' ? ' active' : ''}`}
          onClick={() => setTab('messages')}
        >
          <Mail size={14} /> Messages
        </button>
        <button
          type="button"
          className={`inbox-tab${tab === 'appointments' ? ' active' : ''}`}
          onClick={() => setTab('appointments')}
        >
          <CalendarCheck size={14} /> Appointments
        </button>
      </div>
      {tab === 'appointments' ? (
        <AdminAppointmentsPanel onToast={onToast} />
      ) : (
      <div style={{ padding: '0 20px 20px' }}>
        {messages.length === 0 ? (
          <p className="empty-state">No messages from parents yet.</p>
        ) : (
          <div className="recent-list">
            {messages.map((msg) => (
              <div key={msg.id} className="recent-item" style={{ flexDirection: 'column', alignItems: 'stretch', gap: '8px' }}>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start' }}>
                  <div>
                    <strong>{msg.sender_name}</strong>
                    <span>{CATEGORY_LABELS[msg.category]} · {new Date(msg.created_at).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}</span>
                  </div>
                  <span className={`status-pill${msg.status === 'new' ? ' status-suspended' : ''}`}>
                    {msg.status === 'new' ? 'New' : msg.status === 'read' ? 'Read' : 'Replied'}
                  </span>
                </div>
                <p style={{ margin: 0, color: 'var(--text-muted)', fontSize: '0.875rem' }}>{msg.message_body}</p>
                {msg.admin_reply && (
                  <div style={{ background: 'var(--surface-2)', borderRadius: '8px', padding: '10px 12px' }}>
                    <small style={{ color: 'var(--text-muted)', display: 'block', marginBottom: '4px' }}>Admin reply</small>
                    <p style={{ margin: 0, fontSize: '0.875rem' }}>{msg.admin_reply}</p>
                  </div>
                )}
                <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
                  {msg.status === 'new' && (
                    <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => void handleMarkRead(msg.id)}>
                      <CheckCheck size={13} /> Mark as read
                    </button>
                  )}
                  {replyingTo === msg.id ? (
                    <div style={{ width: '100%', display: 'flex', flexDirection: 'column', gap: '8px' }}>
                      <textarea value={replyText} onChange={(e) => setReplyText(e.target.value)} rows={2} placeholder="Write your reply…" maxLength={2000} />
                      <div style={{ display: 'flex', gap: '8px' }}>
                        <button type="button" className="primary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} disabled={busy} onClick={() => void handleReply(msg.id)}>
                          <Send size={13} /> {busy ? 'Sending…' : 'Send reply'}
                        </button>
                        <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => { setReplyingTo(null); setReplyText(''); }}>
                          Cancel
                        </button>
                      </div>
                    </div>
                  ) : (
                    <button type="button" className="secondary-button" style={{ padding: '6px 12px', fontSize: '0.8125rem' }} onClick={() => { setReplyingTo(msg.id); setReplyText(msg.admin_reply ?? ''); }}>
                      <CornerUpLeft size={13} /> {msg.admin_reply ? 'Edit reply' : 'Reply'}
                    </button>
                  )}
                </div>
              </div>
            ))}
          </div>
        )}
      </div>
      )}
    </section>
  );
}
