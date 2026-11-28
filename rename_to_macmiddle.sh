#!/bin/bash
# Renomme le projet MiddleButton -> MacMiddle.
#
# À lancer depuis la RACINE du projet (le dossier qui contient Package.swift),
# avec le script rangé AILLEURS (ex. ~/Downloads), pour qu'il ne se modifie pas
# lui-même en cours d'exécution :
#
#   cd /chemin/vers/le/projet
#   bash ~/Downloads/rename_to_macmiddle.sh
#
# Ce qui est fait :
#   1. remplacement dans le contenu des fichiers texte (noms de classes,
#      libellés, variable d'environnement, identifiant de bundle, README...) :
#        MiddleButton -> MacMiddle      (noms, libellés, classes)
#        MIDDLEBUTTON -> MACMIDDLE      (variables d'environnement)
#        middleButton -> macMiddle      (identifiants camelCase)
#        middlebutton -> macmiddle      (identifiant de bundle, minuscules)
#   2. renommage des fichiers et dossiers dont le nom contient "MiddleButton"
#      (git mv si le fichier est suivi par Git, mv sinon, pour garder l'historique) ;
#   3. suppression du cache de compilation .build/ (régénéré au prochain build).
#
# Les dossiers .git, .build et build ne sont pas touchés (hors .build/ supprimé).

set -euo pipefail

if [ ! -f Package.swift ]; then
    echo "Erreur : lance ce script depuis la racine du projet (là où se trouve Package.swift)." >&2
    exit 1
fi

SELF="$(basename "$0")"

echo "==> 1/3 Remplacement dans le contenu des fichiers..."
# -I ignore les fichiers binaires (icônes PNG, .DS_Store, zip...)
files=$(grep -rIl -i "middlebutton" \
    --exclude-dir=.git --exclude-dir=.build --exclude-dir=build --exclude-dir=.swiftpm \
    --exclude="$SELF" . || true)

for f in $files; do
    perl -pi -e '
        s/MiddleButton/MacMiddle/g;
        s/MIDDLEBUTTON/MACMIDDLE/g;
        s/middleButton/macMiddle/g;
        s/middlebutton/macmiddle/g;
        s/0x4D42/0x4D4D/g;          # marqueur interne "MB" -> "MM"
        s{// "MB"}{// "MM"}g;
    ' "$f"
    echo "    modifié : $f"
done

echo "==> 2/3 Renommage des fichiers et dossiers..."
# -depth : les enfants sont renommés avant leur dossier parent.
# La liste est établie AVANT de renommer quoi que ce soit.
paths=$(find . -depth -name '*MiddleButton*' \
    -not -path './.git/*' -not -path './.build/*' -not -path './build/*')

in_git=0
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then in_git=1; fi

while IFS= read -r old; do
    [ -z "$old" ] && continue
    dir="$(dirname "$old")"
    base="$(basename "$old")"
    new="$dir/${base//MiddleButton/MacMiddle}"
    if [ "$in_git" = 1 ] && git ls-files --error-unmatch "$old" >/dev/null 2>&1; then
        git mv "$old" "$new"
    else
        mv "$old" "$new"
    fi
    echo "    $old -> $new"
done <<< "$paths"

echo "==> 3/3 Nettoyage du cache de compilation..."
rm -rf .build

echo ""
echo "==> Vérification : occurrences restantes d'un ancien nom (hors .git/.build/build)"
if grep -rIn -i -E "middlebutton|middleclick" \
    --exclude-dir=.git --exclude-dir=.build --exclude-dir=build --exclude="$SELF" . ; then
    echo "    ^ à examiner à la main (un ancien nom 'MiddleClick' est peut-être voulu, ex. historique)."
else
    echo "    aucune."
fi
if find . -iname '*middlebutton*' -not -path './.git/*' -not -path './.build/*' -not -path './build/*' | grep -q .; then
    echo "    fichiers ou dossiers encore nommés à l'ancienne :"
    find . -iname '*middlebutton*' -not -path './.git/*' -not -path './.build/*' -not -path './build/*'
fi

echo ""
echo "Terminé. Pense à :"
echo "  - supprimer l'ancien build/MiddleButton.app et l'ancienne entrée 'Ouverture à la connexion' ;"
echo "  - réautoriser MacMiddle.app (Accessibilité + Surveillance des saisies) :"
echo "    l'identifiant de bundle a changé, macOS le considère comme une nouvelle app ;"
echo "  - (facultatif) reprendre tes réglages enregistrés, rangés sous l'ancien identifiant :"
echo "      defaults export com.oliv.middlebutton - | defaults import com.oliv.macmiddle -"
echo "  - recompiler : ./build_app.sh"
