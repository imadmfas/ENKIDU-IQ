/**
 * «المحلل الذكي» — explainable analysis of a clinic month.
 * Deterministic rules over the clinic's own figures (no patient data, no external AI service),
 * so every statement can be traced to a number. A language-model narrative can be layered
 * on top later; these computed facts would be its only input.
 */
export interface MonthInput {
  visits: number;
  completedVisits: number;
  noShows: number;
  paidVisits: number;
  revenueIqd: number;
  treatmentRevenueIqd?: number; // dental instalments included in revenueIqd
  unpaidIqd: number;
  expensesIqd: number;
  expensesByCategory: Record<string, number>;
  netIqd: number;
  avgWaitMinutes: number | null;
  previous: { revenueIqd: number; expensesIqd: number; netIqd: number };
  daysInMonth: number;
  elapsedDays: number;
}

export interface Insight {
  level: 'good' | 'info' | 'warning';
  title: string;
  body: string;
}

const iqd = (n: number) => `${Math.round(n).toLocaleString('en-US')} د.ع`;
const CATEGORY_AR: Record<string, string> = { RENT: 'الإيجار', ELECTRICITY: 'الكهرباء والمولدة', SALARIES: 'رواتب الموظفين', SUPPLIES: 'المستلزمات', DENTAL_LAB: 'مختبر التعويضات السنية', MAINTENANCE: 'الصيانة', OTHER: 'مصروفات أخرى' };

export function clinicInsights(m: MonthInput): Insight[] {
  const out: Insight[] = [];
  const treatment = m.treatmentRevenueIqd ?? 0;
  const avgFee = m.paidVisits ? (m.revenueIqd - treatment) / m.paidVisits : 0;

  // Net result and margin
  if (m.revenueIqd > 0) {
    const margin = Math.round((m.netIqd / m.revenueIqd) * 100);
    out.push({
      level: m.netIqd >= 0 ? 'good' : 'warning',
      title: m.netIqd >= 0 ? `صافي ربح الشهر ${iqd(m.netIqd)}` : `خسارة الشهر ${iqd(-m.netIqd)}`,
      body: `الإيراد المستلَم ${iqd(m.revenueIqd)} والمصروفات ${iqd(m.expensesIqd)}، أي هامش ${margin}٪.`,
    });
  } else if (m.expensesIqd > 0) {
    out.push({ level: 'warning', title: 'لا إيراد مسجّل هذا الشهر', body: `سُجّلت مصروفات بقيمة ${iqd(m.expensesIqd)} دون كشفيات مدفوعة. سجّل الدفع عند إنهاء كل زيارة.` });
  }

  // Projection for the running month
  if (m.elapsedDays > 0 && m.elapsedDays < m.daysInMonth && m.revenueIqd > 0) {
    const projected = (m.revenueIqd / m.elapsedDays) * m.daysInMonth;
    out.push({ level: 'info', title: `التوقّع لنهاية الشهر: ${iqd(projected)}`, body: `بحسب معدل أول ${m.elapsedDays} يومًا. الصافي المتوقّع ${iqd(projected - m.expensesIqd)} إذا بقيت المصروفات كما هي.` });
  }

  // Break-even
  if (treatment > 0) {
    out.push({ level: 'info', title: `إيراد خطط العلاج والأقساط: ${iqd(treatment)}`, body: `أي ${Math.round((treatment / Math.max(1, m.revenueIqd)) * 100)}٪ من إيراد الشهر، والباقي من الكشفيات.` });
  }
  if (avgFee > 0 && m.expensesIqd > treatment) {
    const needed = Math.ceil((m.expensesIqd - treatment) / avgFee);
    out.push({
      level: m.paidVisits >= needed ? 'good' : 'info',
      title: `نقطة التعادل: ${needed} كشفية`,
      body: `بمتوسط كشفية ${iqd(avgFee)} تحتاج العيادة ${needed} كشفية مدفوعة لتغطية مصروفات الشهر، وتحقق منها ${m.paidVisits}.`,
    });
  }

  // Largest cost and salaries share
  const cats = Object.entries(m.expensesByCategory).sort((a, b) => b[1] - a[1]);
  if (cats.length && m.expensesIqd > 0) {
    const [top, value] = cats[0];
    out.push({ level: 'info', title: `أكبر بند صرف: ${CATEGORY_AR[top] ?? top}`, body: `${iqd(value)} أي ${Math.round((value / m.expensesIqd) * 100)}٪ من مجموع المصروفات.` });
  }
  const salaries = m.expensesByCategory.SALARIES ?? 0;
  if (m.revenueIqd > 0 && salaries / m.revenueIqd > 0.4) {
    out.push({ level: 'warning', title: 'الرواتب مرتفعة نسبةً إلى الإيراد', body: `الرواتب تعادل ${Math.round((salaries / m.revenueIqd) * 100)}٪ من الإيراد. راجع توزيع ساعات عمل الموظفين على أوقات الذروة.` });
  }

  // Unpaid fees
  if (m.unpaidIqd > 0) out.push({ level: 'warning', title: `كشفيات غير محصّلة: ${iqd(m.unpaidIqd)}`, body: 'زيارات مكتملة لم يُسجَّل دفعها. تحقّق منها قبل إغلاق الشهر.' });

  // No-shows
  if (m.visits >= 10 && m.noShows / m.visits > 0.1) {
    out.push({ level: 'warning', title: `نسبة عدم الحضور ${Math.round((m.noShows / m.visits) * 100)}٪`, body: 'فعّل تأكيد الحجز يدويًّا أو اتصل بالمراجعين قبل الموعد بيوم لتقليل المواعيد الضائعة.' });
  }

  // Waiting time
  if (m.avgWaitMinutes !== null) {
    out.push(
      m.avgWaitMinutes > 30
        ? { level: 'warning', title: `متوسط الانتظار ${m.avgWaitMinutes} دقيقة`, body: 'الانتظار طويل؛ جرّب زيادة مدة الموعد أو تقليل عدد الحجوزات في ساعة الذروة.' }
        : { level: 'good', title: `متوسط الانتظار ${m.avgWaitMinutes} دقيقة`, body: 'تنظيم المواعيد جيد.' },
    );
  }

  // Month-on-month
  if (m.previous.revenueIqd > 0 && m.revenueIqd > 0 && m.elapsedDays >= m.daysInMonth) {
    const change = Math.round(((m.revenueIqd - m.previous.revenueIqd) / m.previous.revenueIqd) * 100);
    out.push({ level: change >= 0 ? 'good' : 'info', title: `الإيراد ${change >= 0 ? 'ارتفع' : 'انخفض'} ${Math.abs(change)}٪ عن الشهر السابق`, body: `الشهر السابق ${iqd(m.previous.revenueIqd)}.` });
  }

  if (!out.length) out.push({ level: 'info', title: 'لا توجد بيانات كافية بعد', body: 'سجّل الكشفيات والمصروفات (الإيجار، الكهرباء، الرواتب) ليبدأ التحليل.' });
  return out;
}
