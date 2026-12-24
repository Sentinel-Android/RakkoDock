"""Harvest a prepared bundle and package its source-controlled version with wixl."""
from pathlib import Path
import hashlib
import re
import subprocess
import sys
import uuid
import xml.etree.ElementTree as ET

project = Path(__file__).resolve().parents[1]
bundle = Path(sys.argv[1]).resolve()
output = Path(sys.argv[2]).resolve()
version = re.search(r'^version: ([0-9.]+)\+\d+$', (project / 'pubspec.yaml').read_text(), re.M)[1]
ns = 'http://schemas.microsoft.com/wix/2006/wi'
product_path = project / 'windows/installer/Product.wxs'
product = ET.parse(product_path).find('{'+ns+'}Product')
if product.get('Version') != version:
    raise SystemExit('pubspec.yaml and MSI ProductVersion differ; update the source declarations together')
ET.register_namespace('', ns)
def node(parent, tag, **attrs):
    return ET.SubElement(parent, '{'+ns+'}'+tag, attrs)
def identifier(prefix, name):
    return prefix + hashlib.md5(name.encode()).hexdigest().upper()
wix = ET.Element('{'+ns+'}Wix')
directory = node(node(wix, 'Fragment'), 'DirectoryRef', Id='INSTALLDIR')
components = []
def harvest(folder, parent):
    for path in sorted(folder.iterdir()):
        if path.name.startswith('.'):
            continue
        relative = path.relative_to(bundle).as_posix()
        if path.is_dir():
            harvest(path, node(parent, 'Directory', Id=identifier('dir', relative), Name=path.name))
        else:
            component_id = identifier('cmp', relative)
            components.append(component_id)
            component = node(parent, 'Component', Id=component_id,
                Guid='{'+str(uuid.uuid5(uuid.NAMESPACE_URL, 'dev.aditusan.ftp/RakkoDock/'+relative)).upper()+'}', Win64='yes')
            node(component, 'File', Id=identifier('fil', relative), Name=path.name,
                 Source='$(var.BundleDir)/'+relative, KeyPath='yes')
harvest(bundle, directory)
group = node(node(wix, 'Fragment'), 'ComponentGroup', Id='FtpFiles')
for component in components:
    node(group, 'ComponentRef', Id=component)
ET.indent(wix, space='  ')
files = project / 'windows/installer/Files.wxs'
ET.ElementTree(wix).write(files, encoding='utf-8', xml_declaration=True)
output.mkdir(parents=True, exist_ok=True)
target = output / f'RakkoDock-Windows-x64-{version}.msi'
subprocess.run(['wixl', '-a', 'x64', '-D', 'BundleDir='+str(bundle),
    '-D', 'AppIcon='+str(project/'windows/runner/resources/app_icon.ico'), '-o', str(target),
    str(product_path), str(files)], check=True)
print(target)
