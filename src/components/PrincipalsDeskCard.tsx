import { useEffect, useState } from 'react';
import { fetchPrincipalMessage, type PrincipalMessage } from '@/lib/principalMessage';

export function PrincipalsDeskCard({ variant = 'student' }: { variant?: 'student' | 'staff' }) {
  const [message, setMessage] = useState<PrincipalMessage | null>(null);
  const [loaded, setLoaded] = useState(false);

  useEffect(() => {
    let active = true;
    void (async () => {
      const { message: msg } = await fetchPrincipalMessage();
      if (!active) return;
      setMessage(msg);
      setLoaded(true);
    })();
    return () => { active = false; };
  }, []);

  if (!loaded || !message) return null;

  const greeting = variant === 'staff' ? message.staff_greeting : message.greeting;
  const body = variant === 'staff' ? message.staff_body : message.body;
  const paragraphs = body.split('\n').filter((p) => p.trim().length > 0);

  return (
    <section className="principals-desk-card">
      <div className="principals-desk-header" />
      <div className="principals-desk-body">
        {message.photo_url ? (
          <div className="principals-desk-photo-wrap">
            <img src={message.photo_url} alt={message.principal_name} className="principals-desk-photo" />
          </div>
        ) : (
          <div className="principals-desk-photo-wrap">
            <div className="principals-desk-photo-placeholder">
              {message.principal_name.split(' ').map((w) => w[0]).join('').slice(0, 2).toUpperCase()}
            </div>
          </div>
        )}
        <div className="principals-desk-content">
          <span className="principals-desk-eyebrow">Principal&apos;s Desk</span>
          <h3 className="principals-desk-greeting">{greeting}</h3>
          <div className="principals-desk-message">
            {paragraphs.map((para, i) => (
              <p key={i}>{para}</p>
            ))}
          </div>
          <div className="principals-desk-signature">
            <strong>{message.principal_name}</strong>
            <small>{message.designation}</small>
          </div>
        </div>
      </div>
    </section>
  );
}
