// Worker du MASTER EPG (11 sources publiques + payante).
//
// Deploye sous plusieurs noms, un par marque. Chaque nom donne une URL
// distincte a remettre aux clients ; toutes servent le meme flux, et
// n'importe quel nom de fichier finissant par .gz / .xml / .xmltv fonctionne.
//
//   https://x.epglive.workers.dev/1.gz
//   https://8ktv.epglive.workers.dev/epg.gz
//
// Voir worker-common.js pour la logique (R2 puis repli GitHub).

import { createWorker } from "./worker-common.js";

export default createWorker({
  objectKey: "master_epg.xml.gz",
  label: "Master EPG",
});
