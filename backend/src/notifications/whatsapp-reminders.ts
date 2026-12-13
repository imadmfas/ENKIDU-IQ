import { Injectable, Logger } from '@nestjs/common';
import { loadConfig } from '../common/config';

export type VisitReminder = { phone: string; patientName: string; doctorName: string; clinicName: string; date: string; time: string };

const WEEKDAYS = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];

export function weekdayAr(dateStr: string) {
  return WEEKDAYS[new Date(`${dateStr}T12:00:00Z`).getUTCDay()];
}

/** Arabic text used both by the one-tap wa.me link and as the fallback message body. */
export function reminderText(r: Omit<VisitReminder, 'phone'>, missed = false) {
  const when = `يوم ${weekdayAr(r.date)} ${r.date} الساعة ${r.time}`;
  return missed
    ? `مرحباً ${r.patientName}، فاتك موعد المراجعة لدى د. ${r.doctorName} في ${r.clinicName} (${when}). نرجو التواصل مع العيادة لتحديد موعد جديد حتى يطمئن الطبيب على حالتك. — Enkidu IQ`
    : `مرحباً ${r.patientName}، نذكّرك بموعد مراجعتك لدى د. ${r.doctorName} في ${r.clinicName} ${when}. إن تعذّر حضورك يرجى إبلاغ العيادة. — Enkidu IQ`;
}

/** wa.me deep link that opens WhatsApp on the clinic's device with the message ready to send. */
export function waLink(phone: string | null | undefined, text: string) {
  if (!phone) return null;
  return `https://wa.me/${phone.replace(/\D/g, '')}?text=${encodeURIComponent(text)}`;
}

/**
 * Automatic WhatsApp reminders through the WhatsApp Business Cloud API.
 * Active only when a Meta business sender and an approved utility template are configured
 * (WHATSAPP_TOKEN, WHATSAPP_PHONE_NUMBER_ID, WHATSAPP_REMINDER_TEMPLATE); otherwise the
 * clinic uses the one-tap wa.me link from its own phone.
 */
@Injectable()
export class WhatsAppReminderSender {
  private readonly logger = new Logger('WhatsAppReminders');

  get enabled() {
    const w = loadConfig().whatsapp;
    return !!(w.token && w.phoneNumberId && w.reminderTemplate);
  }

  async send(r: VisitReminder): Promise<boolean> {
    if (!this.enabled) return false;
    const w = loadConfig().whatsapp;
    const params = [r.patientName, r.doctorName, r.clinicName, `${weekdayAr(r.date)} ${r.date}`, r.time];
    try {
      const res = await fetch(`https://graph.facebook.com/v21.0/${w.phoneNumberId}/messages`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${w.token}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          messaging_product: 'whatsapp',
          to: r.phone.replace(/\D/g, ''),
          type: 'template',
          template: { name: w.reminderTemplate, language: { code: w.reminderLang }, components: [{ type: 'body', parameters: params.map((text) => ({ type: 'text', text })) }] },
        }),
      });
      if (!res.ok) this.logger.warn(`Reminder delivery failed with HTTP ${res.status}`);
      return res.ok;
    } catch {
      this.logger.warn('Reminder delivery failed (network)');
      return false;
    }
  }
}
