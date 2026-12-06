"""Round-trip tests at the public CLI and file entry points. Run with a built ccad binary."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
CLI = Path(sys.argv[1]).resolve()
PLUGIN = ROOT / "custom_dev/plugins/skp_tag_mapper"


def box(path, kind, position, size):
    x, y, z = size
    row = dict(path=path, kind=kind, tag="A-" + kind.upper(), name=kind,
               position=position, rotation=0, pieces=[dict(
                   vertices=[[0,0,0],[x,0,0],[x,y,0],[0,y,0],[0,0,z],[x,0,z],[x,y,z],[0,y,z]],
                   faces=[[3,2,1,0],[4,5,6,7],[0,1,5,4],[1,2,6,5],[2,3,7,6],[3,0,4,7]])])
    row["digest"] = hashlib.sha256(json.dumps(row).encode()).hexdigest()
    return row


def test(folder):
    project = folder / "link.ccad"
    packet = folder / "selection.ccsync"
    reference = folder / "reference.skp"

    def cli(*args):
        output = subprocess.run([CLI, "--lang", "en", "--plugins", PLUGIN, *args],
                                capture_output=True, encoding="utf-8")
        if output.returncode:
            raise RuntimeError(output.stderr)
        return json.loads(output.stdout)

    def run(command, args, save=False):
        options = ["-p", project] if project.exists() else []
        if save:
            options += ["--save-as", project]
        return cli(*options, "run", command, json.dumps(args))

    def sync(rows, rev, apply=True, removed=None):
        packet.write_text(json.dumps(dict(version=1, units="m", model="demo",
                                         revision=rev, items=rows, removed=removed or [])), encoding="utf8")
        return run("skp_tag_mapper__sync_" + ("apply" if apply else "preview"),
                   dict(path=str(packet)), save=apply)

    wall = box("10.5", "wall", [0,0,0], [5,.2,2.8])
    upper = box("11.5", "wall", [0,0,3], [5,.2,2.8])
    door = box("10.7", "door", [1,0,0], [.9,.2,2.1])
    win = box("10.8", "window", [3,0,.9], [1,.2,1.2])
    win2 = box("11.8", "window", [3,0,3.9], [1,.2,1.2])
    rows = [upper, wall, door, win, win2]
    preview = sync(rows, 1, False)
    assert preview["create"] == 5 and not preview["review"], preview
    applied = sync(rows, 1)
    assert applied["applied"] and applied["create"] == 5, applied
    assert sync(rows, 1)["unchanged"] == 5
    def elements(cat):
        return run("elements_list", dict(category=cat))
    def element(i):
        return run("element_get", dict(id=i))
    door_id = elements("door")[0]["id"]
    wall_id = element(door_id)["params"]["host"]
    windows = [element(e["id"]) for e in elements("window")]
    assert len({e["params"]["host"] for e in windows}) == 2
    assert len({e["level"]["id"] for e in windows}) == 2
    extended = box("10.5", "wall", [0,0,0], [7,.2,2.8])
    change = sync([extended], 2)
    assert change["update"] == 1 and change["applied"], change
    assert element(wall_id)["params"]["end"][0] == 7
    assert element(door_id)["params"]["host"] == wall_id
    assert len(elements("window")) == 2
    assert sync([wall], 1)["review"], "out-of-order packet accepted"
    run("element_set", dict(id=wall_id, params={"end":[6,.1]}), True)
    assert sync([box("10.5","wall",[0,0,0],[8,.2,2.8])], 3)["review"]
    assert element(wall_id)["params"]["end"][0] == 6
    assert sync([], 4, removed=["10.5"])["review"]
    removed = sync([], 5, removed=["10.8"])
    assert removed["delete"] == 1 and removed["applied"], removed
    assert sync([win], 1)["review"], "stale packet recreated deleted opening"
    def indoor(path, kind, x, width=1):
        row = box(path, kind, [x, 4, 0], [width, .5, 1])
        row["pieces"][0]["color"] = [130, 85, 50]
        row["shape_id"] = hashlib.sha256(json.dumps([kind, row["pieces"]]).encode()).hexdigest()
        return row

    kinds = ["furniture", "casework", "plumbing", "lighting", "electrical", "generic"]
    rows_interior = [indoor(str(50+i), kind, i) for i, kind in enumerate(kinds)]
    first = sync(rows_interior, 6)
    assert first["applied"] and first["create"] == 6, first
    def linked(path):
        return next(element(e["id"]) for e in elements("component")
                    if run("plugin_data_get", dict(plugin="skp_tag_mapper", element=e["id"]))["source_path"] == path)
    chair = linked("50")
    copy = indoor("65", "furniture", 9)
    assert sync([copy], 7)["create"] == 1
    assert linked("65")["type"]["id"] == chair["type"]["id"]
    change = sync([indoor("50", "furniture", 5)], 8)
    assert change["update"] == 1 and element(chair["id"])["params"]["position"] == [5,4], change
    assert linked("50")["id"] == chair["id"]
    changed = sync([indoor("50","furniture",5,2),indoor("65","furniture",9,2)],9)
    assert changed["update"] == 2 and linked("50")["type"]["id"] == linked("65")["type"]["id"], changed
    assert sync([indoor("65","furniture",9,2)],9)["unchanged"] == 1
    assert run("type_get",{"type":linked("52")["type"]["id"]})["params"]["def"]["kind"] == "Plumbing"
    def report():
        return run("skp_tag_mapper__finish_quantities", {})
    assert report()["items"] == []
    ceiling = indoor("701","ceiling_finish",0)
    # Three rectangles forming a 4 x 3 panel less a 2 x 1 notch, triangulated as in SU.
    vertices, faces = [], []
    for x,y,w,h in [(0,0,4,2),(0,2,1,1),(3,2,1,1)]:
        i=len(vertices)
        vertices += [[x,y,0],[x+w,y,0],[x+w,y+h,0],[x,y+h,0]]
        faces += [[i,i+1,i+2],[i,i+2,i+3]]
    ceiling["pieces"] = [dict(vertices=vertices,faces=faces)]
    floor = indoor("702","floor_finish",0,4)
    wall_finish = indoor("703","wall_finish",0,5)
    base = indoor("704","skirting",0,6)
    assert sync([ceiling,floor,wall_finish,base],10)["create"] == 4
    result=report()
    assert not result["review"], result
    assert {k:v["quantity"] for k,v in result["totals"].items()} == {
        "ceiling_finish":10,"floor_finish":2,"wall_finish":5,"skirting":6}, result
    assert sync([indoor("704","skirting",0,7)],11)["update"] == 1
    assert report()["totals"]["skirting"]["quantity"] == 7
    assert sync([],12,removed=["704"])["delete"] == 1
    assert "skirting" not in report()["totals"]
    def slab_and_host_regression():
        # Template finishes remain fixed while the core takes the measured thickness.
        slab = box("801","floor",[20,0,0],[3,2,.05])
        lower = box("802","wall",[20,0,0],[1,.12,.9])
        lintel = box("803","wall",[20,0,2.1],[1,.12,.7])
        opening = box("804","window",[20,0,.9],[1,.12,1.2])
        head = box("805","wall",[24,0,2.1],[.9,.12,.7])
        doorway = box("806","door",[24,0,0],[.9,.12,2.1])
        bands = [slab,lower,lintel,opening,head,doorway]
        assert sync(bands,13,False)["create"] == 5
        result = sync(bands,13)
        assert result["applied"] and result["create"] == 5, result
        assert sync(bands,13)["unchanged"] == 6
        host = next(e for e in elements("wall") if
            (run("plugin_data_get", dict(plugin="skp_tag_mapper", element=e["id"])) or {}).get("upper_source")=="803")
        assert abs(element(host["id"])["derived"]["thickness"]-.12)<1e-7
        mapped = run("plugin_data_get", dict(plugin="skp_tag_mapper"))["sync"]["paths"]
        assert mapped["803"]["ids"] == mapped["802"]["ids"] == [host["id"]]
        assert element(mapped["804"]["ids"][0])["params"]["host"] == host["id"]
        assert sync([],14,removed=["803"])["review"]
        raised = box("804","window",[20,0,1.0],[1,.12,1.2])
        assert sync([raised],15)["update"] == 1
        assert abs(element(mapped["804"]["ids"][0])["params"]["sill_height"]-1)<1e-7
        floor = element(mapped["801"]["ids"][0])
        layers = run("type_get", {"type":floor["type"]["id"]})["params"]["layers"]
        assert abs(sum(v["thickness"] for v in layers)-.05)<1e-7
    exported = run("skp_tag_mapper__sync_reference", dict(path=str(reference)))
    assert exported["elements"] >= 4 and reference.stat().st_size > 0
    imported = cli("run", "skp_import", json.dumps(dict(path=str(reference))))
    assert imported["faces"] > 0
    # Undo must be exercised in one session. A fresh CLI only loads saved model data.
    packet.write_text(json.dumps(dict(version=1,units="m",model="demo",revision=1,items=rows,removed=[])))
    macro = folder / "undo.ccmacro"
    macro.write_text(json.dumps([
        dict(command="skp_tag_mapper__sync_apply",args=dict(path=str(packet))),
        dict(command="undo",args={}),dict(command="elements_list",args={}),
        dict(command="plugin_data_get",args=dict(plugin="skp_tag_mapper"))]))
    steps = cli("script", macro)
    assert steps[-2]["result"] == [] and steps[-1]["result"] is None, steps[-2:]
    project = folder / "wall-bands.ccad"
    slab_and_host_regression()
    print("SU link: selection sync, shared opening hosts, measured layers, undo and SKP round trip passed")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="cc-su-link-") as tmp:
        test(Path(tmp))
