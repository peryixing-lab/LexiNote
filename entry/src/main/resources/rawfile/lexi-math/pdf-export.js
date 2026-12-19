(function () {
  'use strict';

  function renderMathNodes(root) {
    var nodes = root.querySelectorAll('[data-latex]');
    for (var i = 0; i < nodes.length; i += 1) {
      var node = nodes[i];
      var latex = node.getAttribute('data-latex') || '';
      var displayMode = node.classList.contains('math-block');
      if (!latex) { continue; }
      if (typeof window.katex !== 'undefined' && typeof window.katex.render === 'function') {
        try {
          window.katex.render(latex, node, {
            displayMode: displayMode,
            throwOnError: false,
            strict: 'ignore',
            trust: false
          });
          continue;
        } catch (_err) {
          // Fall through to plain LaTeX fallback.
        }
      }
      node.textContent = displayMode ? ('$$' + latex + '$$') : ('$' + latex + '$');
      node.classList.add('math-fallback');
    }
  }

  function waitImages(root) {
    var imgs = root.querySelectorAll('img');
    var tasks = [];
    for (var i = 0; i < imgs.length; i += 1) {
      var img = imgs[i];
      if (img.complete) { continue; }
      tasks.push(new Promise(function (resolve) {
        var settled = false;
        var done = function () {
          if (settled) { return; }
          settled = true;
          resolve();
        };
        img.addEventListener('load', done, { once: true });
        img.addEventListener('error', done, { once: true });
        setTimeout(done, 1500);
      }));
    }
    return Promise.all(tasks);
  }

  window.lexiRenderPdf = function (jobId, bodyHtml) {
    var root = document.getElementById('doc-root');
    if (root) {
      root.innerHTML = typeof bodyHtml === 'string' ? bodyHtml : '';
      renderMathNodes(root);
    }
    var fontsReady = (document.fonts && document.fonts.ready)
      ? document.fonts.ready.catch(function () {})
      : Promise.resolve();
    var imgsReady = root ? waitImages(root) : Promise.resolve();
    Promise.all([fontsReady, imgsReady]).then(function () {
      requestAnimationFrame(function () {
        requestAnimationFrame(function () {
          if (window.lexiPdfBridge && typeof window.lexiPdfBridge.ready === 'function') {
            window.lexiPdfBridge.ready(String(jobId || ''));
          }
        });
      });
    });
    return 'ok';
  };
})();
