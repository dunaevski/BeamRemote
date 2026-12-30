"""Verify packaging without Xcode. Run from repository root."""
from pathlib import Path
import json, plistlib, struct
project=plistlib.loads(Path('Beam.xcodeproj/project.pbxproj').read_bytes())
objects=project['objects']
targets=[objects[oid] for oid in objects[project['rootObject']]['targets']]
assert [t['name'] for t in targets]==['Beam','BeamWidgets']
for target in targets:
    files=set()
    for pid in target['buildPhases']:
        phase=objects[pid]
        for fid in phase['files']:
            item=objects[fid]
            if 'fileRef' not in item: continue
            ref=objects[item['fileRef']]
            if ref['sourceTree']=='BUILT_PRODUCTS_DIR': continue
            assert Path(ref['path']).exists(),ref['path']
            files.add(ref['path'])
    assert not any(n.endswith(('.p12','.der','.key','.jks')) for n in files)
    assert 'Shared/House.swift' in files and 'Shared/Actions.swift' in files
    if target['name']=='BeamWidgets':
        assert files=={'Shared/House.swift','Shared/Actions.swift','Widgets/BeamWidget.swift'}
    else:
        for directory in ['App','Native','Vendor','Shared']:
            for file in Path(directory).rglob('*.swift'):assert str(file) in files,file
        assert target['dependencies'] and target['packageProductDependencies']
        assert 'Assets.xcassets' in files
app,widget=[plistlib.loads(Path(p).read_bytes()) for p in ['Info.plist','Widgets/Info.plist']]
for key in ['CFBundleVersion','CFBundleShortVersionString','BeamGroup']:assert app[key]==widget[key]
folder=Path('Assets.xcassets/AppIcon.appiconset')
icon=folder/json.loads((folder/'Contents.json').read_text())['images'][0]['filename']
assert struct.unpack('>IIBB',icon.read_bytes()[16:26])==(1024,1024,8,2)
print('Beam: targets, versions, shared inputs, app icon and resources OK')
