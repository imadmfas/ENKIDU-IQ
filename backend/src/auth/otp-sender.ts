import { Injectable, Logger } from '@nestjs/common';
import { loadConfig } from '../common/config';

export abstract class OtpSender {
  abstract send(phoneE164: string, code: string): Promise<void>;
}

/**
 * Development/test driver: keeps the last code in memory so automated tests can
 * read it. Refused at startup in production (see config.ts). Codes are never logged.
 */
@Injectable()
export class ConsoleOtpSender extends OtpSender {
  private readonly logger = new Logger('OTP');
  static readonly outbox = new Map<string, string>();

  async send(phone: string, code: string) {
    ConsoleOtpSender.outbox.set(phone, code);
    this.logger.log(`Development OTP issued for …${phone.slice(-4)} (read it from the dev outbox endpoint)`);
  }
}

/**
 * WhatsApp Business Cloud API driver using an approved "authentication" template.
 * Requires a Meta Business account, a verified sender number and an approved template;
 * these are deployment prerequisites (see docs/deployment.md).
 */
@Injectable()
export class WhatsAppOtpSender extends OtpSender {
  async send(phone: string, code: string) {
    const cfg = loadConfig().whatsapp;
    const res = await fetch(`https://graph.facebook.com/v21.0/${cfg.phoneNumberId}/messages`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${cfg.token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        messaging_product: 'whatsapp',
        to: phone.replace('+', ''),
        type: 'template',
        template: {
          name: cfg.template,
          language: { code: cfg.lang },
          components: [
            { type: 'body', parameters: [{ type: 'text', text: code }] },
            { type: 'button', sub_type: 'url', index: '0', parameters: [{ type: 'text', text: code }] },
          ],
        },
      }),
    });
    if (!res.ok) {
      // Do not include the response body: it may echo the phone number.
      throw new Error(`WhatsApp OTP delivery failed with HTTP ${res.status}`);
    }
  }
}
