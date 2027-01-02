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
        assert files=={'Shared/House.swift','Shared/Actions.swift','Shared/Relay.swift','Widgets/BeamWidget.swift','Native/ADB.swift','Native/ADBWire.swift','Native/Secure.swift','Android/catalog/BeamCatalog.dex'}
    else:
        for directory in ['App','Native','Vendor','Shared']:
            for file in Path(directory).rglob('*.swift'):assert str(file) in files,file
        assert target['dependencies'] and target['packageProductDependencies']
        assert 'Assets.xcassets' in files
        assert 'Android/catalog/BeamCatalog.dex' in files
        dex=Path('Android/catalog/BeamCatalog.dex').read_bytes()
        assert dex.startswith(b'dex\n') and len(dex)<65536 and b'BEAM_PANEL ' in dex and b'enabled_notification_listeners' in dex
app,widget=[plistlib.loads(Path(p).read_bytes()) for p in ['Info.plist','Widgets/Info.plist']]
for key in ['CFBundleVersion','CFBundleShortVersionString','BeamGroup']:assert app[key]==widget[key]
alternates=['AppIconRing','AppIconRemote']
for name in ['AppIcon']+alternates:
    folder=Path('Assets.xcassets')/(name+'.appiconset')
    icon=folder/json.loads((folder/'Contents.json').read_text())['images'][0]['filename']
    assert struct.unpack('>IIBB',icon.read_bytes()[16:26])==(1024,1024,8,2),name
for cid in objects[targets[0]['buildConfigurationList']]['buildConfigurations']:
    assert objects[cid]['buildSettings']['ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES'].split()==alternates
settings=Path('App/Settings.swift').read_text()
assert all('"'+name+'"' in settings for name in alternates)
print('Beam: targets, versions, shared inputs, app icon and resources OK')
workflow=Path('.github/workflows/beam.yml').read_text()
assert 'path: Beam.ipa' in workflow and '*.ipa' not in workflow
assert 'verify_ipa.py' in Path('build.sh').read_text()
assert app['NSSupportsLiveActivities'] is True
widget_source=Path('Widgets/BeamWidget.swift').read_text()
assert 'StaticConfiguration(kind:"BeamRoom"' in widget_source
assert 'Укажите IP Xiaomi' not in widget_source
assert 'projectorIP' not in Path('Shared/Actions.swift').read_text()
assert widget['NSExtension']['NSExtensionPointIdentifier']=='com.apple.widgetkit-extension'
copies=[objects[i] for i in targets[0]['buildPhases'] if objects[i]['isa']=='PBXCopyFilesBuildPhase']
assert any(phase['dstSubfolderSpec']==13 and any(objects[item]['fileRef']==targets[1]['productReference'] for item in phase['files']) for phase in copies)
print('Beam: widget embedding and single IPA workflow OK')
