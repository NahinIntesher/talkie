/**
 * Sets the browser tab's name. Next.js writes its own <title> from the page metadata, sometimes after our code
 * ran (first load, some navigations), and the browser shows the first <title> in <head>. So the wanted name is
 * kept here and put back whenever <head> changes.
 */
let wanted: string | null = null;
let watcher: MutationObserver | null = null;

function apply() {
  if (wanted === null) return;
  const titles = document.head.querySelectorAll('title');
  if (!titles.length) {
    document.title = wanted;
    return;
  }
  titles.forEach((title) => {
    if (title.textContent !== wanted) title.textContent = wanted;
  });
}

/** `null` gives the tab back to the page's own title (e.g. when leaving the app for the landing page). */
export function setTabTitle(text: string | null) {
  if (typeof document === 'undefined') return;
  wanted = text;
  if (text === null) return;
  apply();
  if (!watcher) {
    watcher = new MutationObserver(apply);
    watcher.observe(document.head, { childList: true, subtree: true, characterData: true });
  }
}
