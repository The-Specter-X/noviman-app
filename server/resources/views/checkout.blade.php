<!doctype html><html lang="fa" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>تأیید خرید · نویمَن</title><style>body{color-scheme:dark;background:#16131c;color:#f4eef7;font:18px/1.9 system-ui;max-width:32rem;margin:10vh auto;padding:1.5rem}button{background:#dbc9ff;color:#231a32;border:0;border-radius:.7rem;padding:.7rem 1.2rem;margin:.3rem;font:inherit}</style>
<h1>{{ $o->kind==='topup'?'افزایش موجودی':'خرید ترجمه' }}</h1>
<p>حساب {{ $username }} · {{ fa($o->coins) }} سکه</p>
@if($translation)<p>{{ $translation->title }} · {{ $translation->group->name }}</p>@endif
@if($o->kind==='topup')<p>{{ fa($o->rials) }} ریال</p>@endif
@if($o->mode!=='live')<p>محیط آزمایشی · بدون پرداخت واقعی</p>@endif
@if($form==='confirm' && $o->state==='created')
<form method="post" action="{{ route('mobile.checkout.confirm',$o->id,false) }}">@csrf<button>تأیید و ادامه</button></form>
@elseif($form==='simulate')
<form method="post" action="{{ route('mobile.checkout.simulate',$o->id,false) }}">@csrf<button name="outcome" value="paid">موفق</button><button name="outcome" value="cancel">لغو</button><button name="outcome" value="delay">تأخیر در بازگشت</button></form>
@else
<p>{{ ['completed'=>'انجام شد','failed'=>'پرداخت ناموفق','owned'=>'از قبل خریداری شده','insufficient'=>'موجودی کافی نیست','price_changed'=>'قیمت تغییر کرده است','cancelled'=>'لغو شده'][$o->state]??'در انتظار بررسی' }}</p><p>برای مشاهدهٔ وضعیت به برنامه برگردید.</p>
@endif
</html>
