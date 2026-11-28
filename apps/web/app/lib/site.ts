// Public identity of the service, shown on the about page and in the footer.
// Leave a contact field empty to hide it. Everything here is published, so only put in what may be public.
export const SITE = {
  name: "FileTransfer.ir",
  operator: "مهدی بانشی",
  operatorUrl: "https://mbaneshi.ir",
  address: "",
  postalCode: "",
  phone: "",
  email: "",
  // WhatsApp in international form, digits only (wa.me needs it this way). Used for receipts and messages.
  whatsapp: "989177171260",
  // Version of the legal texts. Change it whenever a legal page changes in meaning.
  termsVersion: "۱٫۰",
  termsDate: "۵ آذر ۱۴۰۵",
};

// Card-to-card payment until the online gateway exists. Shown only to logged-in users, on the payment step.
export const PAYMENT = {
  card: "5022291082282748",
  holder: "مهدی بانشی",
};

// wa.me link with a ready-made message.
export const whatsappLink = (text: string) => `https://wa.me/${SITE.whatsapp}?text=${encodeURIComponent(text)}`;

export const LEGAL_LINKS = [
  { href: "/terms", label: "شرایط استفاده" },
  { href: "/acceptable-use", label: "محتوای ممنوع" },
  { href: "/privacy", label: "حریم خصوصی" },
  { href: "/refund", label: "بازگشت وجه" },
  { href: "/report", label: "گزارش تخلف و شکایت" },
  { href: "/about", label: "درباره و تماس" },
];
