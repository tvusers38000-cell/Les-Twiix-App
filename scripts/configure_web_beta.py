"""Validate public Firebase Web settings, then configure a compiled beta."""

import argparse
import json
import re
from pathlib import Path

PROJECT = "les-twiix"
SENDER = "259034172860"
FIELDS = ("apiKey", "appId", "projectId", "authDomain", "messagingSenderId")


def validated_config(raw):
    if not isinstance(raw, dict):
        raise ValueError("La configuration doit être un objet JSON.")
    out = {}
    for key in FIELDS:
        value = raw.get(key)
        if not isinstance(value, str) or not value.strip():
            raise ValueError(f"Champ Firebase Web requis : {key}")
        out[key] = value.strip()
    if (
        out["projectId"] != PROJECT
        or out["messagingSenderId"] != SENDER
        or not re.fullmatch(fr"1:{SENDER}:web:[a-zA-Z0-9]+", out["appId"])
    ):
        raise ValueError("Utilise l’application Web du projet Firebase Les Twiix.")
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", out["authDomain"]):
        raise ValueError("authDomain doit être un nom de domaine sans URL.")
    bucket = raw.get("storageBucket")
    if isinstance(bucket, str) and bucket.strip():
        out["storageBucket"] = bucket.strip()
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("config", type=Path, help="Configuration Firebase Web au format JSON")
    parser.add_argument("--site", default=Path("build/web"), type=Path)
    args = parser.parse_args()
    destination = args.site / "assets/assets/config/firebase_web.json"
    try:
        if not (args.site / "main.dart.js").is_file() or not destination.is_file():
            raise ValueError("Le dossier ne contient pas une version Web Les Twiix compilée.")
        config = validated_config(json.loads(args.config.read_text(encoding="utf-8-sig")))
        destination.write_text(json.dumps(config, indent=2) + "\n", encoding="utf-8")
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print("La version web est configurée pour Les Twiix.")


if __name__ == "__main__":
    main()
