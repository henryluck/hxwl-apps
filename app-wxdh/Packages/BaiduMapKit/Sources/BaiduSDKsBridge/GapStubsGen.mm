// 缺口桩（v3 · 8.0.0 完整包后大幅缩水）
// 历史：6.5.8 时代曾需 407 个桩（44 libc++ RTTI 全零 vtable + 175 pb _fields +
// 4 fft + CDuiString/CharNext + ~180 引擎族），评审发现其中 RTTI 桩遮蔽系统 libc++
// 导出（typed catch/dynamic_cast 走空 vtable 即崩）、_fields 桩遮蔽归档内隐藏真实
// 描述符（步行算路解码绑全零 schema）——已全部删除；8.0.0 完整包自含真实定义。
// 若链接报 undefined，按「只补链接缺口、桩不撞真实实现」原则在此追加。
