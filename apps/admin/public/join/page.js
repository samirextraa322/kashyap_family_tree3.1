// The secret part of the link stays after '#', so no web server ever receives it. This page only hands it to the app.
(function () {
  'use strict';
  function show(language) {
    document.documentElement.lang = language;
    document.querySelectorAll('[data-lang]').forEach(function (part) { part.hidden = part.dataset.lang !== language; });
    var button = document.getElementById('language');
    button.textContent = language === 'ne' ? 'English' : 'नेपाली';
    button.lang = language === 'ne' ? 'en' : 'ne';
  }
  function read() {
    var token = /^#([A-Za-z0-9_-]{43})$/.exec(location.hash);
    document.body.classList.toggle('ready', !!token);
    document.querySelectorAll('a.open').forEach(function (link) {
      if (token) link.href = 'kashyapfamily://join#' + token[1];
      else link.removeAttribute('href');
    });
  }
  document.getElementById('language').addEventListener('click', function () {
    show(document.documentElement.lang === 'ne' ? 'en' : 'ne');
  });
  window.addEventListener('hashchange', read);
  show((navigator.languages || [navigator.language]).some(function (l) { return /^ne\b/i.test(l || ''); }) ? 'ne' : 'en');
  read();
})();
