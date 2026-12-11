import { useEffect, useRef, useState } from 'react';
import { AlertTriangle, ImagePlus, Send, Trash2, X } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import {
  BROADCAST_TARGET_ROLES,
  createBroadcast,
  deleteBroadcast,
  fetchAllBroadcasts,
  roleLabel,
  uploadBroadcastImage,
  type BroadcastMessage,
  type BroadcastPriority,
} from '@/lib/adminBroadcast';

export function AdminBroadcastComposer({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [priority, setPriority] = useState<BroadcastPriority>('normal');
  const [targets, setTargets] = useState<string[]>([]);
  const [submitting, setSubmitting] = useState(false);
  const [messages, setMessages] = useState<BroadcastMessage[]>([]);
  const [loading, setLoading] = useState(true);
  const [imageUrl, setImageUrl] = useState<string | null>(null);
  const [uploading, setUploading] = useState(false);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const load = () => {
    void (async () => {
      const { messages: msgs } = await fetchAllBroadcasts();
      setMessages(msgs);
      setLoading(false);
    })();
  };

  useEffect(() => { load(); }, []);

  const toggleTarget = (role: string) => {
    setTargets((current) =>
      current.includes(role) ? current.filter((r) => r !== role) : [...current, role],
    );
  };

  const selectAll = () => {
    setTargets(BROADCAST_TARGET_ROLES.map((r) => r.value));
  };

  const clearAll = () => {
    setTargets([]);
  };

  const allSelected = targets.length === BROADCAST_TARGET_ROLES.length;

  const handleImagePick = async (file: File) => {
    setUploading(true);
    const { url, error } = await uploadBroadcastImage(file);
    setUploading(false);
    if (error) { onToast(error); return; }
    setImageUrl(url);
    onToast('Image attached.');
  };

  const removeImage = () => {
    setImageUrl(null);
    if (fileInputRef.current) fileInputRef.current.value = '';
  };

  const handleSubmit = async () => {
    if (!title.trim() || !body.trim()) {
      onToast('Please enter a title and a message.');
      return;
    }
    if (targets.length === 0) {
      onToast('Please select at least one target role.');
      return;
    }
    setSubmitting(true);
    const { error } = await createBroadcast(
      { title: title.trim(), body: body.trim(), priority, target_roles: targets, image_url: imageUrl },
      profile?.id ?? '',
      profile?.full_name ?? 'Administrator',
    );
    setSubmitting(false);
    if (error) { onToast(error); return; }
    setTitle(''); setBody(''); setPriority('normal'); setTargets([]);
    setImageUrl(null);
    if (fileInputRef.current) fileInputRef.current.value = '';
    onToast('Message posted successfully.');
    load();
  };

  const handleDelete = async (id: string) => {
    const { error } = await deleteBroadcast(id);
    if (error) { onToast(error); return; }
    onToast('Message removed.');
    load();
  };

  return (
    <section className="panel" style={{ marginBottom: '20px' }}>
      <div className="panel-header">
        <div>
          <span className="eyebrow">Principal / Administrator Message</span>
          <h2>Post a broadcast message</h2>
          <p className="panel-subtitle">Send a notice to selected staff and family portals. It appears as a 3D animated banner at the top of their dashboard.</p>
        </div>
        <Send size={20} />
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '14px', padding: '0 20px 20px' }}>
        <label className="form-field">
          <span className="form-label">Title</span>
          <input
            type="text"
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            placeholder="Enter a title for the message"
            maxLength={120}
          />
        </label>

        <label className="form-field">
          <span className="form-label">Message</span>
          <textarea
            value={body}
            onChange={(e) => setBody(e.target.value)}
            placeholder="Write the message body"
            rows={4}
            maxLength={2000}
          />
        </label>

        <div className="broadcast-image-field">
          <span className="form-label">Attach image (optional)</span>
          <div className="broadcast-image-controls">
            <input
              ref={fileInputRef}
              type="file"
              accept="image/png,image/jpeg,image/webp"
              style={{ display: 'none' }}
              onChange={(e) => {
                const file = e.target.files?.[0];
                if (file) void handleImagePick(file);
              }}
            />
            <button
              type="button"
              className="secondary-button"
              disabled={uploading}
              onClick={() => fileInputRef.current?.click()}
            >
              <ImagePlus size={16} /> {uploading ? 'Uploading…' : 'Attach image'}
            </button>
            {imageUrl && (
              <div className="broadcast-image-preview">
                <img src={imageUrl} alt="Attached preview" className="broadcast-image-thumb" />
                <button type="button" className="icon-button" title="Remove image" onClick={removeImage}>
                  <X size={15} />
                </button>
              </div>
            )}
          </div>
        </div>

        <div>
          <span className="form-label">Priority</span>
          <div style={{ display: 'flex', gap: '10px', marginTop: '6px' }}>
            <button
              type="button"
              className={`secondary-button${priority === 'normal' ? ' primary-button' : ''}`}
              onClick={() => setPriority('normal')}
            >
              Normal
            </button>
            <button
              type="button"
              className={`secondary-button${priority === 'urgent' ? ' primary-button' : ''}`}
              onClick={() => setPriority('urgent')}
            >
              <AlertTriangle size={14} /> Urgent
            </button>
          </div>
        </div>

        <div>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
            <span className="form-label">Target roles</span>
            <button type="button" className="text-button" onClick={allSelected ? clearAll : selectAll}>
              {allSelected ? 'Clear all' : 'Select all'}
            </button>
          </div>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: '10px', marginTop: '6px' }}>
            {BROADCAST_TARGET_ROLES.map((role) => (
              <label key={role.value} style={{ display: 'flex', alignItems: 'center', gap: '6px', cursor: 'pointer' }}>
                <input
                  type="checkbox"
                  checked={targets.includes(role.value)}
                  onChange={() => toggleTarget(role.value)}
                />
                <span>{role.label}</span>
              </label>
            ))}
          </div>
        </div>

        <div>
          <button
            type="button"
            className="primary-button"
            disabled={submitting}
            onClick={handleSubmit}
          >
            <Send size={16} /> {submitting ? 'Posting…' : 'Post message'}
          </button>
        </div>
      </div>

      <div style={{ borderTop: '1px solid var(--border-color)', paddingTop: '16px', padding: '16px 20px 0' }}>
        <div className="panel-header" style={{ marginBottom: '10px' }}>
          <div>
            <span className="eyebrow">Active messages</span>
            <h2>Currently visible</h2>
          </div>
        </div>
        {loading ? (
          <p className="empty-state">Loading messages…</p>
        ) : messages.length === 0 ? (
          <p className="empty-state">No active messages. Post one above.</p>
        ) : (
          <div className="recent-list">
            {messages.map((msg) => (
              <div className="recent-item" key={msg.id} style={{ alignItems: 'flex-start' }}>
                <div style={{ flex: 1, minWidth: 0 }}>
                  <div className="parent-notice-top">
                    <strong>{msg.title}</strong>
                    {msg.priority === 'urgent' && <span className="status-pill status-suspended" style={{ color: '#dc2626' }}>Urgent</span>}
                  </div>
                  <small style={{ display: 'block', marginTop: '2px' }}>
                    {new Date(msg.created_at).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}
                    {' · To: '}{msg.target_roles.map(roleLabel).join(', ')}
                  </small>
                  <p style={{ marginTop: '6px', marginBottom: 0 }}>{msg.body}</p>
                  {msg.image_url && (
                    <img src={msg.image_url} alt={msg.title} style={{ marginTop: '8px', maxWidth: '180px', borderRadius: '8px' }} />
                  )}
                </div>
                <button
                  type="button"
                  className="icon-button"
                  title="Remove message"
                  onClick={() => handleDelete(msg.id)}
                >
                  <Trash2 size={16} />
                </button>
              </div>
            ))}
          </div>
        )}
      </div>
    </section>
  );
}
