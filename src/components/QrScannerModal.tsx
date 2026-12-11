import { useEffect, useRef, useState } from 'react';
import { CameraOff, Loader as Loader2, ScanLine, X } from 'lucide-react';
import { decodeQrFromVideo } from '@/lib/qrDecode';

// One shared camera window, used by both the attendance scanner and the gate-pass check.
// It opens the rear camera, reads a QR code from the live picture, and hands the text
// back. The caller decides what the code means; nothing is saved from here.
export function QrScannerModal({ title, hint, onCode, onClose }: {
  title: string;
  hint: string;
  onCode: (text: string) => void | Promise<void>;
  onClose: () => void;
}) {
  const videoRef = useRef<HTMLVideoElement | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  // A card held in front of the camera is read many times a second, so the same code is
  // only handed over once every couple of seconds rather than on every frame.
  const lastRef = useRef<{ text: string; at: number }>({ text: '', at: 0 });
  const [error, setError] = useState<string | null>(null);
  const [ready, setReady] = useState(false);
  const [flash, setFlash] = useState(false);

  // Held in a ref so a caller re-rendering never restarts the camera mid-scan.
  const onCodeRef = useRef(onCode);
  useEffect(() => { onCodeRef.current = onCode; }, [onCode]);

  useEffect(() => {
    let cancelled = false;
    let timer: number | undefined;

    const tick = () => {
      const video = videoRef.current;
      if (!video || video.readyState < 2) return;
      const text = decodeQrFromVideo(video);
      if (!text) return;
      const now = Date.now();
      if (lastRef.current.text === text && now - lastRef.current.at < 2500) return;
      lastRef.current = { text, at: now };
      setFlash(true);
      window.setTimeout(() => setFlash(false), 220);
      void onCodeRef.current(text);
    };

    void (async () => {
      if (!navigator.mediaDevices?.getUserMedia) {
        setError('This browser cannot open the camera. Try a phone or a laptop with a camera, or use a different browser.');
        return;
      }
      try {
        const stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: { ideal: 'environment' } },
          audio: false,
        });
        if (cancelled) {
          stream.getTracks().forEach((track) => track.stop());
          return;
        }
        streamRef.current = stream;
        const video = videoRef.current;
        if (!video) return;
        video.srcObject = stream;
        await video.play().catch(() => undefined);
        if (cancelled) return;
        setReady(true);
        timer = window.setInterval(tick, 320);
      } catch {
        if (!cancelled) {
          setError('The camera could not be opened. Allow camera access for this site in your browser settings, then try again.');
        }
      }
    })();

    return () => {
      cancelled = true;
      if (timer !== undefined) window.clearInterval(timer);
      streamRef.current?.getTracks().forEach((track) => track.stop());
      streamRef.current = null;
    };
  }, []);

  return (
    <div className="notice-overlay" onClick={onClose}>
      <div className="notice-modal qr-scanner-modal" onClick={(event) => event.stopPropagation()}>
        <div className="qr-scanner-head">
          <div>
            <span className="eyebrow">Scan a QR code</span>
            <h2>{title}</h2>
            <p>{hint}</p>
          </div>
          <button className="icon-button" onClick={onClose} aria-label="Close the scanner"><X size={20} /></button>
        </div>

        <div className={`qr-scanner-stage ${ready ? 'live' : ''}`}>
          <video ref={videoRef} playsInline muted className="qr-scanner-video" />
          {ready && (
            <>
              <span className="qr-scanner-frame" aria-hidden="true" />
              <span className={`qr-scanner-sweep ${flash ? 'hit' : ''}`} aria-hidden="true" />
            </>
          )}
          {!ready && !error && (
            <div className="qr-scanner-wait">
              <Loader2 size={26} className="auth-spinner" />
              <span>Starting the camera…</span>
            </div>
          )}
          {error && (
            <div className="qr-scanner-error">
              <CameraOff size={26} />
              <span>{error}</span>
            </div>
          )}
        </div>

        <div className="qr-scanner-foot">
          <ScanLine size={15} />
          <span>Hold the card steady inside the square. The code is read automatically.</span>
          <button type="button" className="secondary-button" onClick={onClose}>Done</button>
        </div>
      </div>
    </div>
  );
}
