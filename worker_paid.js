// Worker du flux PAYANT SEUL (sans les sources publiques).
// Deploye sous le nom `e`.
//
//   https://e.epglive.workers.dev/epg.gz
//
// Sert paid_epg.xml.gz, depose dans R2 par le workflow. Auparavant ce Worker
// tirait directement la Release de epg-merger-v2; ce depot etant passe en
// prive, ses assets ne sont plus telechargeables sans authentification.
//
// Voir worker-common.js pour la logique.

import { createWorker } from "./worker-common.js";

export default createWorker({
  objectKey: "paid_epg.xml.gz",
  label: "Paid EPG",
});
