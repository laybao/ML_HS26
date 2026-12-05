from pathlib import Path
import pandas as pd
import pyreadr

# Projectfolder: one level above "Scripts"
ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "Analysis data"
REPORTS = ROOT / "Reports"


def load_expeditions() -> pd.DataFrame:
    """Lädt den Expeditions-Datensatz für Objective 3 und 4."""
    df = pyreadr.read_r(DATA / "expeditions.rds")[None]
    for c in ["bcdate", "smtdate", "termdate"]:
        df[c] = pd.to_datetime(df[c])
    return df