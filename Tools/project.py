from pathlib import Path
objects=[]
def add(kind, fields):
    key=f'{len(objects)+1:024X}'
    objects.append(f'{key} = {{isa = {kind}; {fields} }};')
    return key
def configs(settings):
    items=[]
    for mode in ['Debug','Release']:
        opt='-Onone' if mode=='Debug' else '-O'
        items.append(add('XCBuildConfiguration',f'name = {mode}; buildSettings = {{ SWIFT_OPTIMIZATION_LEVEL = "{opt}"; {settings} }};'))
    return add('XCConfigurationList','buildConfigurations = ('+','.join(items)+'); defaultConfigurationName = Release;')
pkg=add('XCLocalSwiftPackageReference','relativePath = ".";')
targets=[]; groups=[]; products=[]
for name,sdk in [('Studio','macosx'),('Capture','iphoneos')]:
    app='Parallax'+name
    group=add('PBXFileSystemSynchronizedRootGroup',f'path = Apps/{name}; sourceTree = "<group>";')
    groups.append(group)
    product=add('PBXFileReference',f'explicitFileType = wrapper.application; path = {app}.app; sourceTree = BUILT_PRODUCTS_DIR;')
    products.append(product)
    dep=add('XCSwiftPackageProductDependency',f'package = {pkg}; productName = Parallax;')
    link=add('PBXBuildFile',f'productRef = {dep};')
    phases=[add('PBX'+phase+'BuildPhase','files = ('+(link if phase=='Frameworks' else '')+');') for phase in ['Sources','Frameworks','Resources']]
    config=configs(f'''ALWAYS_SEARCH_USER_PATHS = NO; SDKROOT = {sdk}; INFOPLIST_FILE = Apps/{name}.plist; PRODUCT_NAME = {app}; PRODUCT_BUNDLE_IDENTIFIER = local.parallax.{name}; SWIFT_VERSION = 5.0; MACOSX_DEPLOYMENT_TARGET = 14.0; IPHONEOS_DEPLOYMENT_TARGET = 17.0; TARGETED_DEVICE_FAMILY = 1; CODE_SIGN_STYLE = Automatic;''')
    targets.append(add('PBXNativeTarget',f'''name = {app}; productType = "com.apple.product-type.application"; productReference = {product}; fileSystemSynchronizedGroups = ({group}); buildConfigurationList = {config}; buildPhases = ({','.join(phases)}); packageProductDependencies = ({dep});'''))
    import plistlib
    info=dict(CFBundleExecutable=app,CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)',CFBundleName=app,CFBundlePackageType='APPL',CFBundleShortVersionString='0.6',CFBundleVersion='6',NSBonjourServices=['_parallax._tcp'],NSLocalNetworkUsageDescription='Conectar Capture y Studio en tu red local.')
    if name=='Capture': info.update(NSMicrophoneUsageDescription='Grabar audio junto a los fotogramas cuando actives Mic.',NSMotionUsageDescription='Registrar movimiento de cámara durante la captura.',NSCameraUsageDescription='Capturar RGB y profundidad para PARALLAX.',UILaunchScreen={},UISupportedInterfaceOrientations=['UIInterfaceOrientationLandscapeRight'])
    Path('Apps/'+name+'.plist').write_bytes(plistlib.dumps(info))
main=add('PBXGroup',f'children = ({",".join(groups+products)}); sourceTree = "<group>";')
root=add('PBXProject',f'mainGroup = {main}; buildConfigurationList = {configs("")}; targets = ({",".join(targets)}); packageReferences = ({pkg}); developmentRegion = en; preferredProjectObjectVersion = 77;')
Path('PARALLAX.xcodeproj/project.pbxproj').write_text('// !$*UTF8*$!\n{archiveVersion = 1; objectVersion = 77; objects = {\n'+'\n'.join(objects)+'\n}; rootObject = '+root+';}')
