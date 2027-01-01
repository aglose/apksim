"""A nib whose view gets values of every kind that an NSValue in one can be."""


def build(app, nib, car):
    values = nib.Nib()
    view = nib.view((0, 0, 50, 50))
    kinds = {
        "point": {"NS.special": 1, "NS.pointval": "{1, 2}"},
        "edges": {"NS.special": 12, "NS.edgeval.top": 1.0, "NS.edgeval.left": 2.0, "NS.edgeval.bottom": 3.0, "NS.edgeval.right": 4.0},
        "range": {"NS.special": 4, "NS.rangeval.location": nib.number(5), "NS.rangeval.length": nib.number(6)},
        "turn": {"NS.special": 101, "NS.atval": "[0, 1, -1, 0, 7, 8]"},
        "offset": {"NS.special": 102, "NS.offsetval": "{3, -4}"},
    }
    for name, keys in kinds.items():
        values.attribute(view, f"layer.{name}", nib.Obj("NSValue", keys))
    values.top.append(view)
    values.write(app, "Values")
