"use client";

import { useState } from "react";
import { PLANS, PLAN_DAYS, fa, type Plan } from "../lib/plans";
import { PAYMENT, whatsappLink } from "../lib/site";

// Card-to-card purchase until the online gateway exists:
// pick a plan, pay the exact amount to the card, send the tracking number on WhatsApp, and support activates the plan.
export function BuyPlan({ phone, title }: { phone: string; title: string }) {
  const [planId, setPlanId] = useState<Plan["id"]>("basic");
  const [copied, setCopied] = useState(false);
  const plan = PLANS.find((p) => p.id === planId)!;
  const cardGroups = PAYMENT.card.match(/.{1,4}/g)!.join(" ");

  function copy() {
    navigator.clipboard?.writeText(PAYMENT.card).then(() => { setCopied(true); setTimeout(() => setCopied(false), 2000); }, () => {});
  }

  const message = [
    "سلام، برای فعال‌سازی طرح در FileTransfer.ir",
    `طرح: ${plan.name}`,
    `مبلغ: ${fa(plan.priceToman)} تومان`,
    `شماره موبایل حساب: ${phone}`,
    "شماره پیگیری کارت‌به‌کارت: ",
  ].join("\n");

  return (
    <section className="buy">
      <h3>{title}</h3>
      <div className="planPick" role="radiogroup" aria-label="انتخاب طرح">
        {PLANS.map((p) => (
          <button key={p.id} type="button" role="radio" aria-checked={p.id === planId} className={p.id === planId ? "on" : ""} onClick={() => setPlanId(p.id)}>
            <b>{p.name}</b>
            <span>{fa(p.priceToman)} تومان</span>
            <small>{fa(p.storageGB)} گیگ فضا · {fa(p.downloadGB)} گیگ دانلود</small>
          </button>
        ))}
      </div>

      <ol className="steps">
        <li>
          مبلغ <b>{fa(plan.priceToman)} تومان</b> را به این کارت واریز کنید:
          <div className="cardBox">
            <bdi className="cardNo" dir="ltr">{cardGroups}</bdi>
            <button type="button" className="login" onClick={copy}>{copied ? "کپی شد" : "کپی شماره کارت"}</button>
          </div>
          <span className="muted">به نام {PAYMENT.holder}</span>
        </li>
        <li>
          شمارهٔ پیگیری را در واتس‌اپ برای ما بفرستید. پیام آماده است؛ فقط شمارهٔ پیگیری را اضافه کنید.
          <a className="primary wa" href={whatsappLink(message)} target="_blank" rel="noopener">ارسال رسید در واتس‌اپ</a>
        </li>
        <li>پس از بررسی واریز، طرح {fa(PLAN_DAYS)} روزه روی همین شماره فعال می‌شود و پیامش را در واتس‌اپ می‌گیرید.</li>
      </ol>
    </section>
  );
}
