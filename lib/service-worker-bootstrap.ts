/**
 * Installs the offline service worker before hydration rather than waiting on
 * React, and does so without spending any of the initial-JS budget: the script
 * ships inline in the document instead of inside a client chunk.
 *
 * Each load also asks the active worker to re-read the curriculum version, so a
 * regenerated pack replaces itself without waiting for the worker to be
 * superseded. Failures are swallowed on purpose — offline support is
 * progressive and must never interrupt play.
 */
export const SERVICE_WORKER_BOOTSTRAP_SCRIPT = `(()=>{try{if(!("serviceWorker"in navigator))return;const install=()=>{navigator.serviceWorker.register("/sw.js").then(registration=>{const worker=registration.active||navigator.serviceWorker.controller;if(worker&&worker.postMessage)worker.postMessage({type:"refresh-content"})}).catch(()=>{})};if(document.readyState==="complete")install();else window.addEventListener("load",install,{once:true})}catch(e){}})();`;
