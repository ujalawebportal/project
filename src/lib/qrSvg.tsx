import { renderToStaticMarkup } from 'react-dom/server';
import { QRCodeSVG } from 'qrcode.react';

// The gate pass is printed by writing an HTML string into a hidden frame, so a React
// component cannot appear on that sheet. Rendering the same QR to a string lets the
// printed slip and the on-screen slip carry an identical code. The output is a
// self-contained SVG with a white backing, which stays sharp at any print size.
export function qrSvgMarkup(value: string, sizePx = 90, quietZone = 2): string {
  if (!value) return '';

  try {
    const markup = renderToStaticMarkup(
      <QRCodeSVG
        value={value}
        size={sizePx}
        level="M"
        marginSize={quietZone}
        bgColor="#ffffff"
        fgColor="#16232d"
      />,
    );
    return `<span class="qr-markup">${markup}</span>`;
  } catch {
    return '';
  }
}
