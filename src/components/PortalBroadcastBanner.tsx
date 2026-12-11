import { useEffect, useState } from 'react';
import { AlertTriangle, Megaphone, X } from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { fetchActiveBroadcasts, type BroadcastMessage } from '@/lib/adminBroadcast';

const DISMISS_KEY = 'schooldesk_broadcast_dismissed';

export function PortalBroadcastBanner() {
  const { profile } = useAuth();
  const [messages, setMessages] = useState<BroadcastMessage[]>([]);
  const [dismissed, setDismissed] = useState<string[]>([]);

  useEffect(() => {
    if (!profile?.role) return;
    let active = true;
    void (async () => {
      const { messages: msgs } = await fetchActiveBroadcasts(profile.role);
      if (!active) return;
      setMessages(Array.isArray(msgs) ? msgs : []);
    })();
    return () => { active = false; };
  }, [profile?.role]);

  useEffect(() => {
    try {
      const raw = window.localStorage.getItem(DISMISS_KEY);
      if (raw) setDismissed(JSON.parse(raw));
    } catch { /* ignore */ }
  }, []);

  const dismiss = (id: string) => {
    const next = [...dismissed, id];
    setDismissed(next);
    try { window.localStorage.setItem(DISMISS_KEY, JSON.stringify(next)); } catch { /* ignore */ }
  };

  const visible = (Array.isArray(messages) ? messages : []).filter((m) => m && !dismissed.includes(m.id));
  if (visible.length === 0) return null;

  return (
    <div className="broadcast-banner-stack">
      {visible.map((msg, index) => {
        const urgent = msg.priority === 'urgent';
        return (
          <section
            key={msg.id}
            className={`broadcast-card-3d${urgent ? ' broadcast-card-urgent' : ''}`}
            style={{ animationDelay: `${index * 0.12}s` }}
          >
            <div className="broadcast-card-glow" />
            <div className="broadcast-card-inner">
              <span className="broadcast-card-badge">
                {urgent ? <AlertTriangle size={20} /> : <Megaphone size={20} />}
              </span>
              <div className="broadcast-card-content">
                <div className="broadcast-card-topline">
                  <strong className="broadcast-card-title">{msg.title}</strong>
                  {urgent && <span className="broadcast-card-priority">Urgent</span>}
                  <small className="broadcast-card-date">
                    {new Date(msg.created_at).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}
                  </small>
                </div>
                <p className="broadcast-card-body">{msg.body}</p>
                {msg.image_url && (
                  <div className="broadcast-card-image-wrap">
                    <img src={msg.image_url} alt={msg.title} className="broadcast-card-image" />
                  </div>
                )}
                <small className="broadcast-card-author">
                  — {msg.posted_by_name}, Principal / Administrator
                </small>
              </div>
              <button
                type="button"
                className="broadcast-card-dismiss"
                title="Dismiss"
                onClick={() => dismiss(msg.id)}
              >
                <X size={16} />
              </button>
            </div>
          </section>
        );
      })}
    </div>
  );
}
