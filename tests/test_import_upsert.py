"""JSON-Import mit stabiler extern_id: erneuter Import aktualisiert statt zu duplizieren."""
import io
import json

import pytest
from sqlalchemy.exc import IntegrityError

from app import importers
from app.models import Aufgabe, db, spalten_ergaenzen

A1 = {"extern_id": "qpcr-U-a9-1", "titel": "Cq-Wert", "text": "Erkläre den Cq-Wert.", "loesung": "alt",
      "themen": ["qPCR"], "verwendung": "uebung"}


def test_zweimal_importieren_ergibt_keine_kopie(app):
    with app.app_context():
        vorher = Aufgabe.query.count()
        assert importers.import_aufgaben([A1]) == (1, 0)
        assert importers.import_aufgaben([dict(A1, loesung="neu", punkte=3)]) == (0, 1)
        assert Aufgabe.query.count() == vorher + 1
        a = Aufgabe.query.filter_by(extern_id="qpcr-U-a9-1").one()
        assert a.loesung == "neu" and a.punkte == 3


def test_ohne_extern_id_wie_bisher(app):
    with app.app_context():
        vorher = Aufgabe.query.count()
        ohne = {k: v for k, v in A1.items() if k != "extern_id"}
        assert importers.import_aufgaben([ohne, ohne]) == (2, 0)
        assert Aufgabe.query.count() == vorher + 2


def test_upsert_ersetzt_verknuepfungen(app):
    with app.app_context():
        importers.import_aufgaben([dict(A1, themen=["qPCR", "Alt"])])
        importers.import_aufgaben([dict(A1, themen=["qPCR"])])
        assert [t.name for t in Aufgabe.query.filter_by(extern_id="qpcr-U-a9-1").one().themen] == ["qPCR"]


def test_export_enthaelt_extern_id_und_roundtrip(app, lp):
    with app.app_context():
        importers.import_aufgaben([A1])
    daten = json.loads(lp.get("/lp/aufgaben/export.json").data)
    eintrag = [d for d in daten if d.get("extern_id") == "qpcr-U-a9-1"]
    assert len(eintrag) == 1
    datei = (io.BytesIO(json.dumps(eintrag).encode()), "a.json")
    r = lp.post("/lp/aufgaben/import", data={"datei": datei}, content_type="multipart/form-data",
                follow_redirects=True)
    assert "0 neu, 1 aktualisiert" in r.get_data(as_text=True)
    with app.app_context():
        assert Aufgabe.query.filter_by(extern_id="qpcr-U-a9-1").count() == 1


def test_extern_id_eindeutig(app):
    with app.app_context():
        db.session.add(Aufgabe(titel="x", text="y", extern_id="doppelt"))
        db.session.add(Aufgabe(titel="x", text="y", extern_id="doppelt"))
        with pytest.raises(IntegrityError):
            db.session.commit()
        db.session.rollback()


def test_nachtrag_fuer_bestehende_datenbank(app):
    """Alte Datenbank ohne Spalte: spalten_ergaenzen() fügt Spalte und eindeutigen Index hinzu."""
    with app.app_context():
        if db.engine.dialect.name != "sqlite":
            pytest.skip("nur SQLite")
        db.session.execute(db.text("DROP INDEX IF EXISTS ix_aufgabe_extern_id"))
        db.session.execute(db.text("ALTER TABLE aufgabe DROP COLUMN extern_id"))
        db.session.commit()
        spalten_ergaenzen()
        insp = db.inspect(db.engine)
        assert "extern_id" in {c["name"] for c in insp.get_columns("aufgabe")}
        assert any(i["name"] == "ix_aufgabe_extern_id" and i["unique"] for i in insp.get_indexes("aufgabe"))


def test_duplizieren_uebernimmt_extern_id_nicht(app, lp):
    with app.app_context():
        importers.import_aufgaben([A1])
        aid = Aufgabe.query.filter_by(extern_id="qpcr-U-a9-1").one().id
    lp.post(f"/lp/aufgaben/{aid}/duplizieren", follow_redirects=True)
    with app.app_context():
        kopie = Aufgabe.query.filter(Aufgabe.titel.like("Cq-Wert (Kopie)")).one()
        assert kopie.extern_id is None
