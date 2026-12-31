// What a box may ask of Playwright's server. What isn't listed is refused, with a line in the log.
// Code that runs in the page is no extra power: the page is the box's own. Left out is what
// starts something, names a path on the Mac, or reaches past the page: launch, saveAs, tracing,
// recording, a proxy of its own, Playwright's own requests, and DevTools beyond CDP below.
const words = (text) => new Set(text.trim().split(/\s+/));
const PAGE = words(`addInitScript close emulateMedia exposeBinding goBack goForward reload requestGC setExtraHTTPHeaders
  setNetworkInterceptionPatterns setViewportSize keyboardDown keyboardUp keyboardInsertText keyboardType keyboardPress
  mouseMove mouseDown mouseUp mouseClick mouseWheel touchscreenTap accessibilitySnapshot screenshot expectScreenshot
  bringToFront updateSubscription registerLocatorHandler resolveLocatorHandlerNoReply unregisterLocatorHandler
  consoleMessages pageErrors requests ariaSnapshot`);
const FRAME = words(`evalOnSelector evalOnSelectorAll addScriptTag addStyleTag ariaSnapshot blur check click content
  dragAndDrop drop dblclick dispatchEvent evaluateExpression evaluateExpressionHandle fill focus frameElement getAttribute
  goto hover innerHTML innerText inputValue isChecked isDisabled isEnabled isHidden isVisible isEditable press
  querySelector querySelectorAll queryCount selectOption setContent setInputFiles tap textContent title type uncheck
  waitForTimeout waitForFunction waitForSelector expect highlight resolveSelector`);
const HANDLE = words(`dispose evaluateExpression evaluateExpressionHandle getPropertyList getProperty jsonValue
  evalOnSelector evalOnSelectorAll boundingBox check click contentFrame dblclick dispatchEvent fill focus getAttribute
  hover innerHTML innerText inputValue isChecked isDisabled isEditable isEnabled isHidden isVisible ownerFrame press
  querySelector querySelectorAll screenshot scrollIntoViewIfNeeded selectOption selectText setInputFiles tap textContent
  type uncheck waitForElementState waitForSelector`);
const MAY = {
  Root: words('initialize'),
  Browser: words('newContext close'),
  BrowserContext: words(`newPage close addInitScript addCookies cookies clearCookies exposeBinding setExtraHTTPHeaders
    setGeolocation setOffline setNetworkInterceptionPatterns storageState updateSubscription newCDPSession clockInstall
    clockFastForward clockPauseAt clockResume clockRunFor clockSetFixedTime clockSetSystemTime`),
  Page: PAGE, Frame: FRAME, ElementHandle: HANDLE, JSHandle: HANDLE,
  Worker: words('evaluateExpression evaluateExpressionHandle'),
  Request: words('response rawRequestHeaders body'),
  Response: words('body securityDetails serverAddr rawResponseHeaders sizes'),
  Route: words('abort continue fulfill redirectNavigationRequest'),
  BindingCall: words('reject resolve'), Dialog: words('accept dismiss'), Disposable: words('dispose'),
  Artifact: words('stream saveAsStream failure cancel delete'), Stream: words('read close'),
  CDPSession: words('send detach'), APIRequestContext: words('dispose'),
};
// DevTools: measuring, slowing down, and fingers. Nothing that opens or reads a file, or gets at another target.
const CDP = words(`HeapProfiler.collectGarbage Runtime.getHeapUsage Memory.getDOMCounters Performance.enable
  Performance.getMetrics Emulation.setCPUThrottlingRate Input.dispatchTouchEvent Profiler.enable Profiler.disable
  Profiler.setSamplingInterval Profiler.start Profiler.stop`);
const CONTEXT = words(`timeout noDefaultViewport viewport screen ignoreHTTPSErrors javaScriptEnabled bypassCSP userAgent
  locale timezoneId geolocation extraHTTPHeaders offline deviceScaleFactor isMobile hasTouch colorScheme reducedMotion
  forcedColors contrast baseURL serviceWorkers acceptDownloads strictSelectors selectorEngines testIdAttributeName
  storageState`);
const ROUTE = words('timeout requestUrl status headers body isBase64 fetchResponseUid url method postData isFallback errorCode');
const FILES = ['localPaths', 'localDirectory', 'streams', 'directoryStream'];

/** Why a message is refused, or null. `type` is what the server itself said the object is. */
export function refusal(type, method, params) {
  if (params === null || typeof params !== 'object') params = {};
  if (!Object.hasOwn(MAY, type) || !MAY[type].has(method)) return `${type}.${method}`;
  const only = (allowed) => {
    const odd = Object.keys(params).find((key) => !allowed.has(key));
    return odd === undefined ? null : `${type}.${method} with ${odd}`;
  };
  if (method === 'newContext') return only(CONTEXT);
  if (type === 'Route') return only(ROUTE);
  if (type === 'CDPSession' && method === 'send' && !CDP.has(params.method)) return `DevTools ${params.method}`;
  if (method === 'goto' && !/^(https?:|about:blank|data:)/i.test(String(params.url).trim())) return `goto ${params.url}`;
  if (method === 'setInputFiles') return FILES.filter((key) => params[key] !== undefined).map((key) => `${type}.setInputFiles with ${key}`)[0] ?? null;
  return null;
}
