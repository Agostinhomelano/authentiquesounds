// Le bouton « Télécharger » fait ce qui convient à l'appareil.
const agent = navigator.userAgent;
const apple = /iPhone|iPad|iPod/.test(agent) || (/Macintosh/.test(agent) && navigator.maxTouchPoints > 1);
const mine = /Android/.test(agent) ? 'android' : apple ? 'iphone' : 'ordinateur';
const get = document.getElementById('get');
const card = document.getElementById(mine);
card.classList.add('mine');
card.parentNode.prepend(card);
get.href = `#${mine}`;

fetch('/api/v1/app/latest/')
  .then((answer) => (answer.ok ? answer.json() : Promise.reject()))
  .then(({ version, size }) => {
    const apk = document.getElementById('apk');
    apk.hidden = false;
    document.getElementById('apk-details').textContent =
      `Version ${version} · ${Math.round(size / 1e6)} Mo`;
    if (mine === 'android') {
      get.href = apk.href;
      get.download = '';
    }
  })
  .catch(() => {});

// Chrome et Edge proposent eux-mêmes l'installation : on la garde pour les boutons.
let offer;
const install = document.getElementById('install');
addEventListener('beforeinstallprompt', (event) => {
  event.preventDefault();
  offer = event;
  install.hidden = mine !== 'ordinateur';
});
async function ask(event) {
  if (!offer || mine !== 'ordinateur') return;
  event.preventDefault();
  offer.prompt();
  await offer.userChoice;
  offer = null;
  install.hidden = true;
}
install.addEventListener('click', ask);
get.addEventListener('click', ask);
