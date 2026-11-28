import { LEGAL_LINKS, SITE, whatsappLink } from "../lib/site";

export function Footer() {
  return (
    <footer>
      <nav className="footLinks" aria-label="صفحه‌های قانونی">
        {LEGAL_LINKS.map((l) => <a key={l.href} href={l.href}>{l.label}</a>)}
        <a href={whatsappLink("سلام، دربارهٔ FileTransfer.ir پیامی دارم:\n")} target="_blank" rel="noopener">پیام، نظر یا قدردانی در واتس‌اپ</a>
      </nav>
      <div className="footMeta">
        <span>© ۱۴۰۵ <bdi>{SITE.name}</bdi></span>
        <span>اداره‌کننده: <a href={SITE.operatorUrl} rel="me noopener" target="_blank">{SITE.operator}</a></span>
        <span>طراحی و توسعه: <a href={SITE.operatorUrl} rel="noopener" target="_blank"><bdi>mbaneshi.ir</bdi></a></span>
      </div>
    </footer>
  );
}
