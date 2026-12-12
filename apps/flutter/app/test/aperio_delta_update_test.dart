import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:operit2/core/update/AperioDeltaUpdate.dart';

// Vectors generated with Python bsdiff4 (the same library CI uses in
// tools/build_scripts/make_delta_patch.py); vector 2 is a hand-built
// BSDIFF40 patch with forward/backward seeks and an extra block,
// cross-checked with bsdiff4.patch.
const _old1 =
    'QXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVz'
    'dCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRh'
    'IHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBB'
    'cGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0'
    'IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEg'
    'dXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFw'
    'ZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3Qg'
    'cGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1'
    'cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBl'
    'cmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBw'
    'YXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVw'
    'ZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVy'
    'aW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBh'
    'eWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBk'
    'YXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJp'
    'byBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5'
    'bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRh'
    'dGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlv'
    'IGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXls'
    'b2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0'
    'ZSB0ZXN0IHBheWxvYWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8g'
    'ZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxv'
    'YWQuIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkLiBBcGVyaW8gZGVsdGEgdXBkYXRl'
    'IHRlc3QgcGF5bG9hZC4gQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQuIAABAgMEBQYH'
    'CAkKCwwNDg8QERITFBUWFxgZGhscHR4fICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj9A'
    'QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVpbXF1eX2BhYmNkZWZnaGlqa2xtbm9wcXJzdHV2d3h5'
    'ent8fX5/gIGCg4SFhoeIiYqLjI2Oj5CRkpOUlZaXmJmam5ydnp+goaKjpKWmp6ipqqusra6vsLGy'
    's7S1tre4ubq7vL2+v8DBwsPExcbHyMnKy8zNzs/Q0dLT1NXW19jZ2tvc3d7f4OHi4+Tl5ufo6err'
    '7O3u7/Dx8vP09fb3+Pn6+/z9/v8AAQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMk'
    'JSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZXWFlaW1xd'
    'Xl9gYWJjZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXp7fH1+f4CBgoOEhYaHiImKi4yNjo+QkZKTlJWW'
    'l5iZmpucnZ6foKGio6SlpqeoqaqrrK2ur7CxsrO0tba3uLm6u7y9vr/AwcLDxMXGx8jJysvMzc7P'
    '0NHS09TV1tfY2drb3N3e3+Dh4uPk5ebn6Onq6+zt7u/w8fLz9PX29/j5+vv8/f7/AAECAwQFBgcI'
    'CQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKissLS4vMDEyMzQ1Njc4OTo7PD0+P0BB'
    'QkNERUZHSElKS0xNTk9QUVJTVFVWV1hZWltcXV5fYGFiY2RlZmdoaWprbG1ub3BxcnN0dXZ3eHl6'
    'e3x9fn+AgYKDhIWGh4iJiouMjY6PkJGSk5SVlpeYmZqbnJ2en6ChoqOkpaanqKmqq6ytrq+wsbKz'
    'tLW2t7i5uru8vb6/wMHCw8TFxsfIycrLzM3Oz9DR0tPU1dbX2Nna29zd3t/g4eLj5OXm5+jp6uvs'
    '7e7v8PHy8/T19vf4+fr7/P3+/wABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fICEiIyQl'
    'JicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj9AQUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVpbXF1e'
    'X2BhYmNkZWZnaGlqa2xtbm9wcXJzdHV2d3h5ent8fX5/gIGCg4SFhoeIiYqLjI2Oj5CRkpOUlZaX'
    'mJmam5ydnp+goaKjpKWmp6ipqqusra6vsLGys7S1tre4ubq7vL2+v8DBwsPExcbHyMnKy8zNzs/Q'
    '0dLT1NXW19jZ2tvc3d7f4OHi4+Tl5ufo6err7O3u7/Dx8vP09fb3+Pn6+/z9/v8=';
const _new1 =
    'QXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVz'
    'dCBwYXlsb2FkISBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRh'
    'IHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBB'
    'cGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0'
    'IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBBcGVyaW8gZGVsdGEg'
    'dXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFw'
    'ZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3Qg'
    'cGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1'
    'cGRhdGUgdGVzdCBwYXlsb2FkISBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBl'
    'cmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBw'
    'YXlsb2FkISBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVw'
    'ZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBBcGVy'
    'aW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBh'
    'eWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBBcGVyaW8gZGVsdGEgdXBk'
    'YXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJp'
    'byBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5'
    'bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRh'
    'dGUgdGVzdCBwYXlsb2FkISBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlv'
    'IGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXls'
    'b2FkISBBcGVyaW8gZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0'
    'ZSB0ZXN0IHBheWxvYWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBBcGVyaW8g'
    'ZGVsdGEgdXBkYXRlIHRlc3QgcGF5bG9hZCEgQXBlcmlvIGRlbHRhIHVwZGF0ZSB0ZXN0IHBheWxv'
    'YWQhIEFwZXJpbyBkZWx0YSB1cGRhdGUgdGVzdCBwYXlsb2FkISBJTlNFUlRFRC1CTE9DS0lOU0VS'
    'VEVELUJMT0NLSU5TRVJURUQtQkxPQ0tJTlNFUlRFRC1CTE9DS0lOU0VSVEVELUJMT0NLSU5TRVJU'
    'RUQtQkxPQ0tJTlNFUlRFRC1CTE9DS0lOU0VSVEVELUJMT0NLSU5TRVJURUQtQkxPQ0tJTlNFUlRF'
    'RC1CTE9DS//+/fz7+vn49/b19PPy8fDv7u3s6+rp6Ofm5eTj4uHg397d3Nva2djX1tXU09LR0M/O'
    'zczLysnIx8bFxMPCwcC/vr28u7q5uLe2tbSzsrGwr66trKuqqainpqWko6KhoJ+enZybmpmYl5aV'
    'lJOSkZCPjo2Mi4qJiIeGhYSDgoGAf359fHt6eXh3dnV0c3JxcG9ubWxramloZ2ZlZGNiYWBfXl1c'
    'W1pZWFdWVVRTUlFQT05NTEtKSUhHRkVEQ0JBQD8+PTw7Ojk4NzY1NDMyMTAvLi0sKyopKCcmJSQj'
    'IiEgHx4dHBsaGRgXFhUUExIREA8ODQwLCgkIBwYFBAMCAQD//v38+/r5+Pf29fTz8vHw7+7t7Ovq'
    '6ejn5uXk4+Lh4N/e3dzb2tnY19bV1NPS0dDPzs3My8rJyMfGxcTDwsHAv769vLu6ubi3trW0s7Kx'
    'sK+urayrqqmop6alpKOioaCfnp2cm5qZmJeWlZSTkpGQj46NjIuKiYiHhoWEg4KBgH9+fXx7enl4'
    'd3Z1dHNycXBvbm1sa2ppaGdmZWRjYmFgX15dXFtaWVhXVlVUU1JRUE9OTUxLSklIR0ZFRENCQUA/'
    'Pj08Ozo5ODc2NTQzMjEwLy4tLCsqKSgnJiUkIyIhIB8eHRwbGhkYFxYVFBMSERAPDg0MCwoJCAcG'
    'BQQDAgEA//79/Pv6+fj39vX08/Lx8O/u7ezr6uno5+bl5OPi4eDf3t3c29rZ2NfW1dTT0tHQz87N'
    'zMvKycjHxsXEw8LBwL++vby7urm4t7a1tLOysbCvrq2sq6qpqKempaSjoqGgn56dnJuamZiXlpWU'
    'k5KRkI+OjYyLiomIh4aFhIOCgYB/fn18e3p5eHd2dXRzcnFwb25tbGtqaWhnZmVkY2JhYF9eXVxb'
    'WllYV1ZVVFNSUVBPTk1MS0pJSEdGRURDQkFAPz49PDs6OTg3NjU0MzIxMC8uLSwrKikoJyYlJCMi'
    'ISAfHh0cGxoZGBcWFRQTEhEQDw4NDAsKCQgHBgUEAwIBAP/+/fz7+vn49/b19PPy8fDv7u3s6+rp'
    '6Ofm5eTj4uHg397d3Nva2djX1tXU09LR0M/OzczLysnIx8bFxMPCwcC/vr28u7q5uLe2tbSzsrGw'
    'r66trKuqqainpqWko6KhoJ+enZybmpmYl5aVlJOSkZCPjo2Mi4qJiIeGhYSDgoGAf359fHt6eXh3'
    'dnV0c3JxcG9ubWxramloZ2ZlZGNiYWBfXl1cW1pZWFdWVVRTUlFQT05NTEtKSUhHRkVEQ0JBQD8+'
    'PTw7Ojk4NzY1NDMyMTAvLi0sKyopKCcmJSQjIiEgHx4dHBsaGRgXFhUUExIREA8ODQwLCgkIBwYF'
    'BAMCAQB0YWls';
const _patch1 =
    'QlNESUZGNDAsAAAAAAAAADEAAAAAAAAAnAkAAAAAAABCWmg5MUFZJlNZV+3jEQAABcAgVhAQACAA'
    'IZMnoMAtjYKGF3JFOFCQV+3jEUJaaDkxQVkmU1mL5+fdAAAAYADAAAAGCAAgADDNNApU9JukYUYj'
    'vi7kinChIRfPz7pCWmg5MUFZJlNZ5wqaSQAARP//////////////////////////////////////'
    '///////AAjwAAJMABMAATAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABJgAJgACYAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAJMABMAATAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKq'
    'VI0MQZNDITJgAE9TIMmEZNMTAm0GphMmAmmj0TRtCMmEyZMAJkyYRpgBGjATaIwAJgTCNNBphNGA'
    'jCMJkRBMCYkSTImZNCKIsjCak2JuTgjSOJyR5Oidk8JAkSek+J+eAUAoJ4JQihlEgopK0cpBSSlF'
    'LKYU0pxTzwiSPDK4gqJ4h4p4x45UipnkFUKqVYq55J5RWCsnllaPMK2VwkUEgSaDzUISiCvkogsJ'
    'YixnnElZIITeBJkRZSOQWYjSLQTNBZy0EoRpHoIpBHkSg88tJai1lsPQLaW49Et5cC4lyLmS11PS'
    'LsemXc9Q9UlSMvBYSJvJ6xej1z2C9ksR5LXwvpfj2T2i/mAPbMCYIwZhD3DCmGPdMOYg94xJijFm'
    'MMaY4x5kDImSPfMmZQ+Ayplj4TLmYMyZo+I+MzZ8hnDOmeM+aA0JojRmkNKfKfMaY+c+g05qDUmq'
    'NWaw1p9JriXNebA+o+s2JsjZm0NqbY25uDcm6N2bw+w3pvjfnAOCcI+04ZxDinGPuPvOOfgcg/E/'
    'I/M/Q5J+pyjlnMOafsc4/c/g550DonSOmdQ6p/J/R1jrnYOyf2f4do7Z3Dun+neO+f8YyEv/4u5I'
    'pwoSHOFTSSA=';
const _old2 =
    'AwoRGB8mLTQ7QklQV15lbHN6gYiPlp2kq7K5wMfO1dzj6vH4/wYNFBsiKTA3PkVMU1phaG92fYSL'
    'kpmgp661vMPK0djf5u30+wIJEBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL/GzdTb4unw9/4FDBMa'
    'ISgvNj1ES1JZYGdudXyDipGYn6attLvCydDX3uXs8/oBCA8WHSQrMjlAR05VXGNqcXh/ho2Um6Kp'
    'sLe+xczT2uHo7/b9BAsSGSAnLjU8Q0pRWF9mbXR7gomQl56lrLO6wcjP1t3k6/L5AAcOFRwjKjE4'
    'P0ZNVFtiaXB3foWMk5qhqK+2vcTL0tng5+71/AMKERgfJi00O0JJUFdeZWxzeoGIj5adpKuyucDH'
    'ztXc4+rx+P8GDRQbIikwNz5FTFNaYWhvdn2Ei5KZoKeutbzDytHY3+bt9PsCCRAXHiUsMzpBSE9W'
    'XWRrcnmAh46VnKOqsbi/xs3U2+Lp8Pf+BQwTGiEoLzY9REtSWWBnbnV8g4qRmJ+mrbS7wsnQ197l'
    '7PP6AQgPFh0kKzI5QEdOVVxjanF4f4aNlJuiqbC3vsXM09rh6O/2/QQLEhkgJy41PENKUVhfZm10'
    'e4KJkJeepayzusHIz9bd5Ovy+QAHDhUcIyoxOD9GTVRbYmlwd36FjJOaoag=';
const _new2 =
    'wMfO1dzj6vH4/wYNFBsiKTA3PkVMU1phaG92fYSLkpmgp661vMPK0djf5u30+wIJEBceJSwzOkFI'
    'T1ZdZGtyeYCHjpWco6qxuL/GzdTb4unw9/4FDBMaISgvNj1ES1JZYGdudUhFTExPLUVYVFJBYWhv'
    'dn2Ei5KZoKeutbzDytHY3+bt9PsCCRAXHiUs8/oBCA8WHSQrMjlAR05VXGNqcXh/ho2Um6KpsLe+'
    'xczT2uHo7/b9BAsSGSAnLjU8Q0pRWF9mbXR7gomQ';
const _patch2 =
    'QlNESUZGNDBCAAAAAAAAAC0AAAAAAAAAyQAAAAAAAABCWmg5MUFZJlNZS5z0lQAAA21geAwIAQAE'
    'QAAEAEAAAQAgACGKAZlCAaAFGOVV9ABaItGP2pnHxdyRThQkEuc9JUBCWmg5MUFZJlNZCx5N/AAA'
    'AkMAYAABAEAAIAAhmmgzTRKtxxdyRThQkAseTfxCWmg5MUFZJlNZrrQ5MQAAAhYAAAIiRJRAIAAx'
    'BkxBA09IDFg43l4u5IpwoSFdaHJi';

Uint8List _bytes(String b64) => base64Decode(b64);

void main() {
  group('BsPatch.applyBytes', () {
    test('applies a real bsdiff4 patch', () {
      expect(BsPatch.applyBytes(_bytes(_old1), _bytes(_patch1)), _bytes(_new1));
    });

    test('applies a multi-triple patch with seeks and extra data', () {
      expect(BsPatch.applyBytes(_bytes(_old2), _bytes(_patch2)), _bytes(_new2));
    });

    test('rejects a non-BSDIFF40 patch', () {
      expect(
        () => BsPatch.applyBytes(_bytes(_old1), Uint8List.fromList([1, 2, 3])),
        throwsFormatException,
      );
    });

    test('rejects a truncated patch', () {
      final patch = _bytes(_patch1);
      expect(
        () => BsPatch.applyBytes(
          _bytes(_old1),
          patch.sublist(0, patch.length - 10),
        ),
        throwsA(anything),
      );
    });
  });

  group('AperioUpdateManifest', () {
    const body =
        '{'
        '"fromVersion":"2.3.43","fromBuild":129,'
        '"toVersion":"2.3.44","toBuild":130,'
        '"apkName":"operit2-app-android-arm64-v8a-2.0.0-preview.50.apk",'
        '"apkSha256":"ABC123",'
        '"patchName":"aperio-2.3.43+129-to-2.3.44+130.patch",'
        '"patchSha256":"DEF456"'
        '}';

    test('parses and matches installed/target versions', () {
      final manifest = AperioUpdateManifest.tryParseJson(body);
      expect(manifest, isNotNull);
      expect(manifest!.fromLabel, '2.3.43+129');
      expect(manifest.toLabel, '2.3.44+130');
      expect(manifest.apkSha256, 'abc123');
      expect(manifest.matchesInstalled('2.3.43', 129), isTrue);
      expect(manifest.matchesInstalled('2.3.43', 128), isFalse);
      expect(manifest.matchesInstalled('2.3.44', 130), isFalse);
      expect(manifest.matchesTarget('2.3.44', 130), isTrue);
      expect(manifest.matchesTarget('2.3.43', 129), isFalse);
    });

    test('matches installed versionCode with split-per-abi offset', () {
      // Regression: arm64 split-per-abi installs pubspec build 129 as
      // Android versionCode 2129, and PackageInfo.buildNumber reports
      // that, while the manifest/tag/patch name use raw build 129.
      // The update dialog therefore never offered the delta patch.
      final manifest = AperioUpdateManifest.tryParseJson(body)!;
      expect(manifest.matchesInstalled('2.3.43', 2129), isTrue);
      expect(manifest.matchesInstalled('2.3.43', 2130), isFalse);
      expect(manifest.matchesTarget('2.3.44', 2130), isTrue);
      expect(AperioUpdateManifest.canonicalInstalledBuild(2130), 130);
      expect(AperioUpdateManifest.canonicalInstalledBuild(130), 130);
      expect(AperioUpdateManifest.buildsMatch(130, 2130), isTrue);
      expect(AperioUpdateManifest.buildsMatch(130, 131), isFalse);
    });

    test('rejects malformed manifests', () {
      expect(AperioUpdateManifest.tryParseJson('not json'), isNull);
      expect(AperioUpdateManifest.tryParseJson('{}'), isNull);
      expect(
        AperioUpdateManifest.tryParseJson(
          body.replaceFirst('"fromBuild":129', '"fromBuild":"129"'),
        ),
        isNull,
      );
    });
  });
}
