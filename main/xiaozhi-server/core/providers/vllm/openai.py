import openai
import json
from urllib.parse import urlparse
from config.logger import setup_logging
from core.utils.util import check_model_key
from core.providers.vllm.base import VLLMProviderBase

TAG = __name__
logger = setup_logging()

# 视觉回答会直接转 TTS，要求简短且不含 Markdown 标记
VISION_PROMPT_SUFFIX = "（请使用中文，用一两句话直接回答，不要使用 Markdown、列表或标题；回答会直接转为语音。）"

# 需要禁用思考模式的平台域名及其对应参数（与 LLM provider 保持一致）
THINKING_DISABLED_DOMAINS = {
    "aliyuncs.com": {"enable_thinking": False},
    "deepseek.com": {"thinking": {"type": "disabled"}},
    "bigmodel.cn": {"thinking": {"type": "disabled"}},
    "moonshot.cn": {"thinking": {"type": "disabled"}},
    "volces.com": {"thinking": {"type": "disabled"}},
    "modelarts-maas.com": {"thinking": {"type": "disabled"}},
}

# 强制思考模型不接受该参数注入
THINKING_DISABLED_MODEL_EXCLUSIONS = {
    "modelarts-maas.com": ("glm-5.3",),
}


class VLLMProvider(VLLMProviderBase):
    def __init__(self, config):
        self.model_name = config.get("model_name")
        self.api_key = config.get("api_key")
        # 可选实例级思考控制: keep/空=按域名默认, off=强制关闭
        self.thinking_mode = str(config.get("thinking") or "").strip().lower()
        if "base_url" in config:
            self.base_url = config.get("base_url")
        else:
            self.base_url = config.get("url")

        param_defaults = {
            "max_tokens": (150, int),
            "temperature": (0.7, lambda x: round(float(x), 1)),
            "top_p": (1.0, lambda x: round(float(x), 1)),
        }

        for param, (default, converter) in param_defaults.items():
            value = config.get(param)
            try:
                setattr(
                    self,
                    param,
                    converter(value) if value not in (None, "") else default,
                )
            except (ValueError, TypeError):
                setattr(self, param, default)

        model_key_msg = check_model_key("VLLM", self.api_key)
        if model_key_msg:
            logger.bind(tag=TAG).error(model_key_msg)
        self.client = openai.OpenAI(api_key=self.api_key, base_url=self.base_url)

    def _thinking_disable_params(self) -> dict:
        """取当前端点对应的禁思考参数，未知端点回退到通用的 thinking 字段。"""
        domain = urlparse(self.base_url or "").netloc.lower()
        for disabled_domain, params in THINKING_DISABLED_DOMAINS.items():
            if disabled_domain in domain:
                return params
        return {"thinking": {"type": "disabled"}}

    def _apply_thinking_disabled(self, request_params: dict):
        """思考模式控制: 实例配置(thinking)优先, 否则按域名默认表。"""
        if self.thinking_mode in ("keep", "passthrough", "default"):
            return

        domain = urlparse(self.base_url or "").netloc.lower()
        model_name = (self.model_name or "").lower()

        if self.thinking_mode in ("off", "disabled", "none", "disable"):
            request_params.setdefault("extra_body", {}).update(
                self._thinking_disable_params()
            )
            logger.bind(tag=TAG).info("思考强度=off: 已禁用思考模式(实例配置)")
            return
        if self.thinking_mode in ("low", "medium", "high"):
            request_params.setdefault("extra_body", {}).update(
                {"reasoning_effort": self.thinking_mode, "thinking": {"type": "enabled"}}
            )
            logger.bind(tag=TAG).info(f"思考强度={self.thinking_mode}: 已开启思考模式(实例配置)")
            return

        for disabled_domain, params in THINKING_DISABLED_DOMAINS.items():
            if disabled_domain not in domain:
                continue
            exclusions = THINKING_DISABLED_MODEL_EXCLUSIONS.get(disabled_domain, ())
            if any(ex in model_name for ex in exclusions):
                logger.bind(tag=TAG).info(
                    f"域名 {domain} 命中禁思考规则, 但模型 {self.model_name} 强制思考且拒绝该参数, 跳过注入"
                )
                break
            request_params.setdefault("extra_body", {}).update(params)
            logger.bind(tag=TAG).info(f"为域名 {domain} 禁用思考模式，参数: {params}")
            break

    def response(self, question, base64_image):
        question = f"{question}{VISION_PROMPT_SUFFIX}"
        try:
            messages = [
                {
                    "role": "user",
                    "content": [
                        {"type": "text", "text": question},
                        {
                            "type": "image_url",
                            "image_url": {
                                "url": f"data:image/jpeg;base64,{base64_image}"
                            },
                        },
                    ],
                }
            ]

            request_params = {
                "model": self.model_name,
                "messages": messages,
                "max_tokens": self.max_tokens,
                "temperature": self.temperature,
                "top_p": self.top_p,
                "stream": False,
            }
            self._apply_thinking_disabled(request_params)

            response = self.client.chat.completions.create(**request_params)

            return response.choices[0].message.content

        except Exception as e:
            logger.bind(tag=TAG).error(f"Error in response generation: {e}")
            raise
