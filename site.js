(function () {
  var toggle = document.querySelector("[data-nav-toggle]");
  var nav = document.querySelector("[data-nav]");
  if (toggle && nav) {
    toggle.addEventListener("click", function () {
      var open = nav.classList.toggle("is-open");
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    });
    nav.querySelectorAll("a").forEach(function (link) {
      link.addEventListener("click", function () {
        nav.classList.remove("is-open");
        toggle.setAttribute("aria-expanded", "false");
      });
    });
  }

  function detectOs() {
    var ua = navigator.userAgent || "";
    if (/Windows/i.test(ua)) return "windows";
    if (/Mac OS X|Macintosh/i.test(ua)) return "macos";
    return "linux";
  }

  function posixOs(os) {
    return os === "macos" ? "macos" : "linux";
  }

  function applyOs(os) {
    var windows = os === "windows";
    document.querySelectorAll("[data-os-install]").forEach(function (block) {
      block.setAttribute("data-os", os);
      var current = block.querySelector("[data-os-current]");
      var reveal = block.querySelector("[data-os-reveal]");
      if (current) {
        current.textContent = windows ? "Windows (run powershell and paste below command)" : os === "macos" ? "macOS" : "Linux";
      }
      if (reveal) {
        reveal.textContent = windows ? "Show Linux / macOS install" : "Show Windows install";
      }
      block.querySelectorAll("[data-linux][data-windows]").forEach(function (node) {
        node.textContent = node.getAttribute(windows ? "data-windows" : "data-linux");
      });
    });
    document.querySelectorAll("[data-os-note]").forEach(function (note) {
      var key = windows ? "data-windows" : os === "macos" ? "data-macos" : "data-linux";
      var text = note.getAttribute(key) || note.getAttribute(windows ? "data-windows" : "data-linux");
      if (text) note.textContent = text;
    });
  }

  var detectedOs = detectOs();
  var shownOs = detectedOs;
  applyOs(shownOs);

  document.querySelectorAll("[data-os-reveal]").forEach(function (button) {
    button.addEventListener("click", function () {
      shownOs = shownOs === "windows" ? posixOs(detectedOs) : "windows";
      applyOs(shownOs);
    });
  });

  document.querySelectorAll("[data-copy]").forEach(function (button) {
    button.addEventListener("click", function () {
      var target = document.getElementById(button.getAttribute("data-copy"));
      if (!target) return;
      var text = target.innerText;
      var done = function () {
        var previous = button.textContent;
        button.textContent = "Copied";
        setTimeout(function () {
          button.textContent = previous;
        }, 1400);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done).catch(function () {});
      }
    });
  });
})();
