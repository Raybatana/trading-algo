# NEXT_STEPS — Finalisation Phase 1

## Pourquoi ce fichier ?

Le sandbox depuis lequel j'ai travaillé n'a pas pu supprimer les fichiers temporaires `git/objects/*/tmp_obj_*` (protection macOS sur le mount). **Tous tes fichiers sont copiés et stagés**, mais les 2 derniers commits doivent être finalisés depuis **ton terminal Mac**.

## État actuel du repo

- ✅ `git init` fait, branche `main`
- ✅ Commit `v0 baseline: MABE 4V2 80 (live) + PropFirmGuard_Bridge` persisté
- ✅ Tag `v-live-2026-05-01-MABE-4V2-80` posé
- ✅ Branche `experiments/ray-bot-v4` créée
- ⏳ **20 fichiers stagés non commités** (famille MABE history + RAY BOT V4 expérimentations)

## Ce que tu dois lancer (3 commandes, copier-coller)

Ouvre Terminal, puis :

```bash
cd ~/Projets/trading-algo

# 1. Nettoyer les tmp_obj_ orphelins (que le sandbox ne pouvait pas)
find .git/objects -name "tmp_obj_*" -delete

# 2. Commiter l'historique MABE + RAY BOT V4 sur main (tout en un)
git commit -m "Import historique famille MABE + RAY BOT V4 (sources .mq5)"

# 3. (Optionnel mais recommandé) Déplacer les RAY BOT V4 sur leur branche dédiée
#    Ça nécessite un peu plus de manip — voir section ci-dessous.
```

## Optionnel : séparer RAY BOT V4 sur sa branche

Si tu veux que RAY BOT V4 ne pollue pas `main` (recommandé) :

```bash
cd ~/Projets/trading-algo

# Désinstaller RAY BOT V4 de main
git rm -r ea-experiments/
git commit -m "Move RAY BOT V4 to dedicated branch"

# Récupérer les fichiers depuis le snapshot Archives et les mettre sur la branche
git checkout experiments/ray-bot-v4
mkdir -p ea-experiments/ray-bot-v4

# Copier les fichiers depuis le snapshot que j'ai créé
SNAP=~/Archives/critical-eas-snapshot-2026-05-01/from-Experts
cp -p "$SNAP/RAY_BOT_v4_1_FINAL_XAUUSD_M15.mq5"          ea-experiments/ray-bot-v4/v4_1_2026-03-15.mq5
cp -p "$SNAP/RAY_BOT_v4_2_FINAL_XAUUSD_M15.mq5"          ea-experiments/ray-bot-v4/v4_2_2026-04-04.mq5
cp -p "$SNAP/RAY_BOT_V4_3_FINAL_XAUUSD_M15.mq5"          ea-experiments/ray-bot-v4/v4_3_2026-03-19.mq5
cp -p "$SNAP/RAY_BOT_V4_4_FINAL_XAUUSD_M15.mq5"          ea-experiments/ray-bot-v4/v4_4_2026-03-19.mq5
cp -p "$SNAP/RAY_BOT_V4_5_FINAL_XAUUSD_M15.mq5"          ea-experiments/ray-bot-v4/v4_5_2026-04-04.mq5
cp -p "$SNAP/RAY BOT V4 3B SMC FVG XAUSSD M15·.mq5"      ea-experiments/ray-bot-v4/v4_3B_SMC_FVG_2026-03-25.mq5
cp -p "$SNAP/RAY BOT V4 3C SMC STOP HUNT XAUUSD M15.mq5" ea-experiments/ray-bot-v4/v4_3C_SMC_STOP_HUNT_2026-03-26.mq5
cp -p "$SNAP/RAY BOT V4 3D SMC COMBINE XAUUSD M15.mq5"   ea-experiments/ray-bot-v4/v4_3D_SMC_COMBINE_2026-03-27.mq5

git add -A
git commit -m "Import RAY BOT V4 experiments (sources .mq5)"
git checkout main
```

## Vérification finale

```bash
cd ~/Projets/trading-algo
git log --all --oneline --decorate --graph
git tag
```

Tu devrais voir :
- 2 commits sur `main` (baseline + MABE history)
- 1 commit sur `experiments/ray-bot-v4`
- 1 tag `v-live-2026-05-01-MABE-4V2-80`

## Quand tu auras fini

Reviens me dire et on attaque **Phase 2** (arborescence `~/Projets/` complète + nettoyage iCloud/MQL5) puis **Phase 3** (Desktop + Downloads).
