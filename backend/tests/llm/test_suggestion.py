from jarvis_backend.llm.suggestion import should_suggest_deep_model


def test_positive_signals_trigger_suggestion():
    assert should_suggest_deep_model("Approfondis ça un peu plus stp")
    assert should_suggest_deep_model("Peux-tu creuser le sujet ?")
    assert should_suggest_deep_model("Explique-moi ça en détail")
    assert should_suggest_deep_model("Va plus loin dans ton analyse")
    assert should_suggest_deep_model("Sois plus rigoureux sur ce point")
    assert should_suggest_deep_model("Prends ton temps et analyse en profondeur")


def test_negative_signals_do_not_trigger_suggestion():
    assert not should_suggest_deep_model("Salut, ça va ?")
    assert not should_suggest_deep_model("Merci, c'est parfait comme ça")
    assert not should_suggest_deep_model("Quelle heure est-il ?")
