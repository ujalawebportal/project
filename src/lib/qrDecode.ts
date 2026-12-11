import jsQR from 'jsqr';

// jsQR is a pure-JavaScript decoder, so scanning works on any browser that can open the
// camera — it does not depend on the newer built-in BarcodeDetector API, which is still
// missing from several browsers. The video frame is drawn onto an off-screen canvas and
// handed to the decoder as raw pixels; nothing leaves the device.
export function decodeQrFromVideo(video: HTMLVideoElement): string | null {
  const width = video.videoWidth;
  const height = video.videoHeight;
  if (!width || !height) return null;

  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = height;
  const context = canvas.getContext('2d', { willReadFrequently: true });
  if (!context) return null;
  context.drawImage(video, 0, 0, width, height);

  const image = context.getImageData(0, 0, width, height);
  const found = jsQR(image.data, image.width, image.height, { inversionAttempts: 'attemptBoth' });
  return found ? found.data : null;
}
