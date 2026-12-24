#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include "ftp_bridge.h"
#include <shlobj.h>
#include <shobjidl.h>
#include <wincrypt.h>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <vector>
#include <algorithm>
#include <cwctype>

namespace {
using Value=flutter::EncodableValue;
using Map=flutter::EncodableMap;
std::string narrow(const std::wstring& value) {
  if(value.empty())return {};
  int count=WideCharToMultiByte(CP_UTF8,0,value.data(),static_cast<int>(value.size()),nullptr,0,nullptr,nullptr);
  std::string out(count,'\0');
  WideCharToMultiByte(CP_UTF8,0,value.data(),static_cast<int>(value.size()),out.data(),count,nullptr,nullptr);
  return out;
}
std::filesystem::path SettingsPath() {
  PWSTR raw=nullptr;
  if(FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData,0,nullptr,&raw)))throw std::runtime_error("Local storage unavailable");
  auto folder=std::filesystem::path(raw)/L"Aditusan"/L"FtpServer";
  CoTaskMemFree(raw);
  std::filesystem::create_directories(folder);
  return folder/L"settings.bin";
}
}

FtpBridge::FtpBridge(HWND window):window_(window) {
  tunnel_job_=CreateJobObjectW(nullptr,nullptr);
  if(tunnel_job_){
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if(!SetInformationJobObject(tunnel_job_,JobObjectExtendedLimitInformation,&limits,sizeof(limits))){
      CloseHandle(tunnel_job_);tunnel_job_=nullptr;
    }
  }
}
FtpBridge::~FtpBridge(){StopWebPeer(peer_);if(tunnel_job_)CloseHandle(tunnel_job_);}

void FtpBridge::Handle(const flutter::MethodCall<Value>& call,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  try {
    if(call.method_name()=="getTunnelLaunch") {
      if(!tunnel_job_)throw std::runtime_error("Tunnel process isolation unavailable");
      std::vector<wchar_t> executable(32768);
      if(!GetModuleFileNameW(nullptr,executable.data(),static_cast<DWORD>(executable.size())))throw std::runtime_error("App path unavailable");
      auto binary=std::filesystem::path(executable.data()).parent_path()/L"cloudflared.exe";
      if(!std::filesystem::is_regular_file(binary))throw std::runtime_error("Tunnel executable missing");
      auto directory=SettingsPath().parent_path()/L"tunnel";
      std::filesystem::create_directories(directory);
      auto config=directory/L"empty.yml";
      std::ofstream(config,std::ios::trunc)<<"{}\n";
      result->Success(Value(Map{{Value("executable"),Value(narrow(binary.wstring()))},
        {Value("directory"),Value(narrow(directory.wstring()))},{Value("config"),Value(narrow(config.wstring()))},
        {Value("environment"),Value(Map{})}}));return;
    }
    if(call.method_name()=="registerTunnelProcess") {
      const auto& args=std::get<Map>(*call.arguments());
      auto pid=std::get<int32_t>(args.at(Value("pid")));
      HANDLE process=OpenProcess(PROCESS_SET_QUOTA|PROCESS_TERMINATE|PROCESS_QUERY_LIMITED_INFORMATION,FALSE,static_cast<DWORD>(pid));
      if(!process)throw std::runtime_error("Tunnel process unavailable");
      BOOL assigned=tunnel_job_&&AssignProcessToJobObject(tunnel_job_,process);
      CloseHandle(process);
      if(!assigned)throw std::runtime_error("Cannot manage tunnel process lifetime");
      result->Success();return;
    }
    if(call.method_name()=="unregisterTunnelProcess"){result->Success();return;}
    if(call.method_name()=="startPeerHost") {
      const auto& args=std::get<Map>(*call.arguments());
      const auto& raw=std::get<std::string>(args.at(Value("url")));
      if(raw.rfind("http://127.0.0.1:",0)!=0)throw std::runtime_error("Invalid host bridge URL");
      const std::wstring url(raw.begin(),raw.end());
      StopWebPeer(peer_);
      const auto profile=SettingsPath().parent_path()/L"peer-engine";
      std::filesystem::create_directories(profile);
      auto pending=std::shared_ptr<flutter::MethodResult<Value>>(std::move(result));
      peer_=StartWebPeer(window_,url,profile.wstring(),[pending](bool ok,const std::string& reason){
        if(ok)pending->Success();else pending->Error("peer",reason);
      });return;
    }
    if(call.method_name()=="stopPeerHost"){StopWebPeer(peer_);result->Success();return;}
    if(call.method_name()=="getAddresses"||call.method_name()=="getNetworkAddresses") {
      ULONG size=16384;std::vector<BYTE> buffer(size);
      auto adapters=reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
      const ULONG flags=GAA_FLAG_SKIP_ANYCAST|GAA_FLAG_SKIP_MULTICAST|GAA_FLAG_SKIP_DNS_SERVER|GAA_FLAG_INCLUDE_GATEWAYS;
      ULONG status=GetAdaptersAddresses(AF_INET,flags,nullptr,adapters,&size);
      if(status==ERROR_BUFFER_OVERFLOW){buffer.resize(size);adapters=reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());status=GetAdaptersAddresses(AF_INET,flags,nullptr,adapters,&size);}
      if(status!=NO_ERROR)throw std::runtime_error("No network addresses");
      flutter::EncodableList addresses;
      for(auto a=adapters;a;a=a->Next){
        if(a->OperStatus!=IfOperStatusUp||a->IfType==IF_TYPE_SOFTWARE_LOOPBACK)continue;
        std::wstring description=a->Description?a->Description:L"";
        std::wstring name=a->FriendlyName?a->FriendlyName:L"Network";
        std::wstring lower=description+L" "+name;
        std::transform(lower.begin(),lower.end(),lower.begin(),[](wchar_t v){return std::towlower(v);});
        bool virtual_adapter=false;
        for(const auto term:{L"vmware",L"virtual",L"vbox",L"vethernet",L"hyper-v",L"loopback",L"tunnel",L"tap-",L"vpn"})
          if(lower.find(term)!=std::wstring::npos)virtual_adapter=true;
        const std::string kind=a->IfType==IF_TYPE_IEEE80211?"wifi":a->IfType==IF_TYPE_ETHERNET_CSMACD?"ethernet":"network";
        for(auto p=a->FirstUnicastAddress;p;p=p->Next){
          if(!p->Address.lpSockaddr||p->Address.lpSockaddr->sa_family!=AF_INET)continue;
          char text[INET_ADDRSTRLEN]{};auto ip=reinterpret_cast<sockaddr_in*>(p->Address.lpSockaddr);
          if(!InetNtopA(AF_INET,&ip->sin_addr,text,sizeof(text)))continue;
          if(call.method_name()=="getAddresses")addresses.emplace_back(std::string(text));
          else addresses.emplace_back(Map{{Value("address"),Value(std::string(text))},{Value("name"),Value(narrow(name))},
            {Value("kind"),Value(kind)},{Value("gateway"),Value(a->FirstGatewayAddress!=nullptr)},{Value("virtual"),Value(virtual_adapter)}});
        }
      }
      result->Success(Value(addresses));return;
    }
    if(call.method_name()=="pickFolder") {
      IFileDialog* dialog=nullptr;
      HRESULT hr=CoCreateInstance(CLSID_FileOpenDialog,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&dialog));
      if(FAILED(hr))throw std::runtime_error("Folder picker unavailable");
      DWORD options=0;dialog->GetOptions(&options);
      dialog->SetOptions(options|FOS_PICKFOLDERS|FOS_FORCEFILESYSTEM|FOS_DONTADDTORECENT);
      dialog->SetTitle(L"Choose a folder to share");
      hr=dialog->Show(window_);
      if(hr==HRESULT_FROM_WIN32(ERROR_CANCELLED)){dialog->Release();result->Success();return;}
      if(FAILED(hr)){dialog->Release();throw std::runtime_error("Could not select folder");}
      IShellItem* item=nullptr;hr=dialog->GetResult(&item);dialog->Release();
      if(FAILED(hr))throw std::runtime_error("Could not read folder");
      PWSTR raw=nullptr;hr=item->GetDisplayName(SIGDN_FILESYSPATH,&raw);item->Release();
      if(FAILED(hr))throw std::runtime_error("Choose a local storage folder");
      const std::filesystem::path path(raw);CoTaskMemFree(raw);
      const auto full=narrow(path.wstring());auto name=narrow(path.filename().wstring());
      if(name.empty())name="Shared drive";
      result->Success(Value(Map{{Value("location"),Value(full)},{Value("label"),Value(full)},
        {Value("name"),Value(name)},{Value("writable"),Value(true)}}));return;
    }
    if(call.method_name()=="loadSettings") {
      std::ifstream file(SettingsPath(),std::ios::binary);
      if(!file){result->Success();return;}
      std::vector<BYTE> bytes((std::istreambuf_iterator<char>(file)),{});
      if(bytes.empty()||bytes.size()>1024*1024)throw std::runtime_error("Invalid settings");
      DATA_BLOB in{static_cast<DWORD>(bytes.size()),bytes.data()},out{};
      if(!CryptUnprotectData(&in,nullptr,nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&out))throw std::runtime_error("Cannot decrypt settings");
      std::string json(reinterpret_cast<char*>(out.pbData),out.cbData);LocalFree(out.pbData);
      result->Success(Value(json));return;
    }
    if(call.method_name()=="saveSettings") {
      const auto& args=std::get<Map>(*call.arguments());
      const auto& json=std::get<std::string>(args.at(Value("json")));
      DATA_BLOB in{static_cast<DWORD>(json.size()),reinterpret_cast<BYTE*>(const_cast<char*>(json.data()))},out{};
      if(!CryptProtectData(&in,L"FTP Server settings",nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&out))throw std::runtime_error("Cannot protect settings");
      auto path=SettingsPath();auto temporary=path;temporary+=L".tmp";
      std::ofstream file(temporary,std::ios::binary|std::ios::trunc);
      file.write(reinterpret_cast<char*>(out.pbData),out.cbData);LocalFree(out.pbData);file.close();
      if(!file||!MoveFileExW(temporary.c_str(),path.c_str(),MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH))throw std::runtime_error("Cannot save settings");
      result->Success();return;
    }
    result->NotImplemented();
  } catch(const std::exception& error) { result->Error("platform",error.what()); }
}
