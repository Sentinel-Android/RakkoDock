#include "peer_webview.h"
#include "../third_party/webview2/WebView2.h"
#include <atomic>
#include <utility>

template<class Interface, typename... Args>
class Callback final : public Interface {
 public:
  Callback(const wchar_t* id, std::function<HRESULT(Args...)> fn):fn_(std::move(fn)) { CLSIDFromString(id,&id_); }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
    if(!out)return E_POINTER;*out=nullptr;
    if(IsEqualIID(id,IID_IUnknown)||IsEqualIID(id,id_)){*out=static_cast<Interface*>(this);AddRef();return S_OK;}return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++refs_; }
  ULONG STDMETHODCALLTYPE Release() override { ULONG refs=--refs_;if(!refs)delete this;return refs; }
  HRESULT STDMETHODCALLTYPE Invoke(Args... args) override { return fn_(args...); }
 private:
  std::atomic<ULONG> refs_{1};GUID id_{};std::function<HRESULT(Args...)> fn_;
};
struct WebPeer {
  ICoreWebView2Controller* controller=nullptr;
  ICoreWebView2* view=nullptr;
  bool stopped=false;
  std::function<void(bool,const std::string&)> completion;
  void Complete(bool ok,const std::string& reason){auto cb=std::move(completion);completion={};if(cb)cb(ok,reason);}
  void Stop(){stopped=true;if(view){view->Stop();view->Release();view=nullptr;}if(controller){controller->Close();controller->Release();controller=nullptr;}Complete(false,"WebRTC host stopped");}
  ~WebPeer(){Stop();}
};
std::shared_ptr<WebPeer> StartWebPeer(HWND parent,const std::wstring& url,
    const std::wstring& profile,std::function<void(bool,const std::string&)> done) {
  auto state=std::make_shared<WebPeer>();state->completion=std::move(done);
  wchar_t file[32768]{};GetModuleFileNameW(nullptr,file,32768);
  std::wstring dll(file);dll=dll.substr(0,dll.find_last_of(L"\\/"))+L"\\WebView2Loader.dll";
  static HMODULE module=LoadLibraryExW(dll.c_str(),nullptr,LOAD_WITH_ALTERED_SEARCH_PATH);
  using Create=HRESULT(STDAPICALLTYPE*)(PCWSTR,PCWSTR,ICoreWebView2EnvironmentOptions*,ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler*);
  auto create=module?reinterpret_cast<Create>(GetProcAddress(module,"CreateCoreWebView2EnvironmentWithOptions")):nullptr;
  if(!create){state->Complete(false,"WebRTC engine loader is missing. Reinstall this build.");return state;}
  using Environment=Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler,HRESULT,ICoreWebView2Environment*>;
  auto environment=new Environment(L"{4e8a3389-c9d8-4bd2-b6b5-124fee6cc14d}",[state,parent,url](HRESULT code,ICoreWebView2Environment* env){
    if(state->stopped)return S_OK;
    if(FAILED(code)||!env){state->Complete(false,"WebRTC requires the Microsoft Edge WebView2 Runtime on this PC.");return S_OK;}
    using Controller=Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler,HRESULT,ICoreWebView2Controller*>;
    auto callback=new Controller(L"{6c4819f3-c9b7-4260-8127-c9f5bde7f68c}",[state,url](HRESULT result,ICoreWebView2Controller* controller){
      if(state->stopped){if(controller)controller->Close();return S_OK;}
      if(FAILED(result)||!controller){state->Complete(false,"Could not start the WebRTC engine.");return S_OK;}
      state->controller=controller;controller->AddRef();
      RECT bounds{0,0,1,1};controller->put_Bounds(bounds);controller->put_IsVisible(FALSE);
      if(FAILED(controller->get_CoreWebView2(&state->view))){state->Complete(false,"WebRTC engine unavailable.");return S_OK;}
      const auto origin=url.substr(0,url.find(L'/',7)+1);
      using Navigation=Callback<ICoreWebView2NavigationStartingEventHandler,ICoreWebView2*,ICoreWebView2NavigationStartingEventArgs*>;
      auto navigation=new Navigation(L"{9adbe429-f36d-432b-9ddc-f8881fbd76e3}",[origin](ICoreWebView2*,ICoreWebView2NavigationStartingEventArgs* args){
        LPWSTR target=nullptr;if(SUCCEEDED(args->get_Uri(&target))&&target){std::wstring value(target);CoTaskMemFree(target);if(value.rfind(origin,0)!=0)args->put_Cancel(TRUE);}return S_OK;
      });
      EventRegistrationToken event{};state->view->add_NavigationStarting(navigation,&event);navigation->Release();
      const HRESULT started=state->view->Navigate(url.c_str());
      state->Complete(SUCCEEDED(started),SUCCEEDED(started)?"":"Could not load the WebRTC host.");return S_OK;
    });
    const HRESULT result=env->CreateCoreWebView2Controller(parent,callback);callback->Release();
    if(FAILED(result))state->Complete(false,"Could not create the WebRTC engine.");return S_OK;
  });
  const HRESULT result=create(nullptr,profile.c_str(),nullptr,environment);environment->Release();
  if(FAILED(result))state->Complete(false,"WebRTC requires the Microsoft Edge WebView2 Runtime on this PC.");
  return state;
}
void StopWebPeer(std::shared_ptr<WebPeer>& peer){if(peer)peer->Stop();peer.reset();}
