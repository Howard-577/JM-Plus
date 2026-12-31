# JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
# exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import plistlib,pathlib
p=pathlib.Path('Rotation.xcodeproj/project.pbxproj')
d=plistlib.loads(p.read_bytes())
o=d['objects']
project=o[d['rootObject']]
def add(isa,**keys):
    key='D1'+format(len(o),'022X')
    o[key]=dict(isa=isa,**keys)
    return key
source=add('PBXFileReference',path='Tests/Rotation.swift',sourceTree='SOURCE_ROOT',lastKnownFileType='sourcecode.swift')
o[project['mainGroup']]['children'].append(source)
prod=add('PBXFileReference',path='RotationTests.xctest',sourceTree='BUILT_PRODUCTS_DIR',explicitFileType='wrapper.cfbundle')
o[project['productRefGroup']]['children'].append(prod)
phase=add('PBXSourcesBuildPhase',files=[add('PBXBuildFile',fileRef=source)],buildActionMask='2147483647',runOnlyForDeploymentPostprocessing='0')
configs=[add('XCBuildConfiguration',name=n,buildSettings=dict(TEST_TARGET_NAME='JMReader',PRODUCT_BUNDLE_IDENTIFIER='app.private.rotationtests',SWIFT_VERSION='5.0',GENERATE_INFOPLIST_FILE='YES',PRODUCT_NAME='RotationTests',TARGETED_DEVICE_FAMILY='1,2',SDKROOT='iphoneos')) for n in ['Debug','Release']]
target=project['targets'][0]
uid=add('PBXNativeTarget',name='RotationTests',productType='com.apple.product-type.bundle.ui-testing',productReference=prod,productName='RotationTests',buildConfigurationList=add('XCConfigurationList',buildConfigurations=configs,defaultConfigurationName='Release'),buildPhases=[phase],dependencies=[add('PBXTargetDependency',target=target)])
project['targets'].append(uid)
project['attributes']['TargetAttributes'][uid]=dict(TestTargetID=target)
p.write_bytes(plistlib.dumps(d))
scheme=p.parent/'xcshareddata/xcschemes/JMReader.xcscheme'
ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid}" BuildableName="RotationTests.xctest" BlueprintName="RotationTests" ReferencedContainer="container:Rotation.xcodeproj"/>'
scheme.write_text(scheme.read_text().replace('JMReader.xcodeproj','Rotation.xcodeproj').replace('</TestAction>',f'<Testables><TestableReference skipped="NO">{ref}</TestableReference></Testables></TestAction>').replace('</BuildActionEntries>',f'<BuildActionEntry buildForTesting="YES">{ref}</BuildActionEntry></BuildActionEntries>'))
