export function Icon({ url }: { url?: string }) {
  return url ? <img className="icon" src={url} alt="" /> : <div className="icon" />;
}
