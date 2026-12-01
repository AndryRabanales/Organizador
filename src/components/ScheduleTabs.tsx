import { useRef, useState } from 'react';
import clsx from 'clsx';
import { useCalendarStore } from '../store/calendarStore';
import { useLanguage } from '../hooks/useLanguage';

interface ScheduleTabsProps {
    /** While editing, the schedule on screen can also be renamed or deleted. */
    editable: boolean;
}

/**
 * Tabs of the schedule table: pick which schedule is on screen (the main one or an extra one,
 * e.g. another person's week) and create new ones. They all share the labels and the hour range.
 */
export function ScheduleTabs({ editable }: ScheduleTabsProps) {
    const { t } = useLanguage();
    const mainScheduleName = useCalendarStore(state => state.mainScheduleName);
    const extraSchedules = useCalendarStore(state => state.extraSchedules);
    const activeScheduleId = useCalendarStore(state => state.activeScheduleId);
    const setActiveSchedule = useCalendarStore(state => state.setActiveSchedule);
    const addSchedule = useCalendarStore(state => state.addSchedule);
    const renameSchedule = useCalendarStore(state => state.renameSchedule);
    const removeSchedule = useCalendarStore(state => state.removeSchedule);

    const [mode, setMode] = useState<'idle' | 'adding' | 'renaming'>('idle');
    const cancelled = useRef(false);

    const tabs: { id: string | null; name: string }[] = [
        { id: null, name: mainScheduleName || t('mySchedule') },
        ...extraSchedules.map(s => ({ id: s.id, name: s.name }))
    ];
    const active = tabs.find(tab => tab.id === activeScheduleId) ?? tabs[0];

    // The name field commits when it loses focus (Enter blurs it, Escape cancels first)
    const commit = (value: string) => {
        const name = value.trim();
        if (!cancelled.current && name) {
            if (mode === 'adding') setActiveSchedule(addSchedule(name));
            else if (mode === 'renaming') renameSchedule(active.id, name);
        }
        cancelled.current = false;
        setMode('idle');
    };

    const iconButton = "flex-none p-1.5 rounded-md border border-slate-200 bg-white/80 text-slate-500 hover:text-slate-700 hover:border-slate-300 transition-colors";

    return (
        <div className="flex items-center justify-center gap-1.5 flex-wrap" role="group" aria-label={t('schedules')}>
            {tabs.map(tab => (
                <button
                    type="button"
                    key={tab.id ?? 'main'}
                    aria-pressed={tab.id === active.id}
                    onClick={() => setActiveSchedule(tab.id)}
                    className={clsx(
                        "max-w-[130px] truncate px-2.5 py-1 rounded-md text-[10px] font-bold uppercase tracking-wider border transition-all",
                        tab.id === active.id
                            ? "bg-emerald-50 border-emerald-500 text-emerald-700 shadow-sm"
                            : "bg-white/80 border-slate-200 text-slate-500 hover:text-slate-700 hover:border-slate-300"
                    )}
                >
                    {tab.name}
                </button>
            ))}

            {mode !== 'idle' ? (
                <input
                    autoFocus
                    type="text"
                    maxLength={30}
                    defaultValue={mode === 'renaming' ? active.name : ''}
                    placeholder={t('scheduleNamePlaceholder')}
                    aria-label={mode === 'renaming' ? t('renameSchedule') : t('addSchedule')}
                    // 16px on phones so iOS does not zoom the page when the field gets focus
                    className="w-36 bg-slate-50 border border-emerald-500 rounded-md px-2 py-0.5 text-base sm:text-xs text-slate-900 placeholder:text-slate-400 outline-none shadow-inner"
                    onKeyDown={(e) => {
                        if (e.key === 'Enter') e.currentTarget.blur();
                        if (e.key === 'Escape') { cancelled.current = true; e.currentTarget.blur(); }
                    }}
                    onBlur={(e) => commit(e.currentTarget.value)}
                />
            ) : (
                <>
                    <button
                        type="button"
                        onClick={() => setMode('adding')}
                        className="flex-none flex items-center gap-1 px-2 py-1 rounded-md text-[10px] font-bold uppercase tracking-wider border border-dashed border-slate-300 text-slate-400 hover:text-emerald-600 hover:border-emerald-500 transition-colors"
                        title={t('addSchedule')}
                        aria-label={t('addSchedule')}
                    >
                        <svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" strokeWidth={3} stroke="currentColor" className="w-3 h-3">
                            <path strokeLinecap="round" strokeLinejoin="round" d="M12 4.5v15m7.5-7.5h-15" />
                        </svg>
                        {tabs.length === 1 && <span>{t('addSchedule')}</span>}
                    </button>
                    {editable && (
                        <button type="button" onClick={() => setMode('renaming')} className={iconButton} title={t('renameSchedule')} aria-label={`${t('renameSchedule')}: ${active.name}`}>
                            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" fill="currentColor" className="w-3 h-3">
                                <path d="m2.695 14.762-1.262 3.155a.5.5 0 0 0 .65.65l3.155-1.262a4 4 0 0 0 1.343-.886L17.5 5.501a2.121 2.121 0 0 0-3-3L3.58 13.419a4 4 0 0 0-.885 1.343Z" />
                            </svg>
                        </button>
                    )}
                    {editable && active.id !== null && (
                        <button
                            type="button"
                            onClick={() => { if (active.id && confirm(t('confirmDeleteSchedule'))) removeSchedule(active.id); }}
                            className={clsx(iconButton, "hover:text-red-500 hover:border-red-300")}
                            title={t('deleteSchedule')}
                            aria-label={`${t('deleteSchedule')}: ${active.name}`}
                        >
                            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" fill="currentColor" className="w-3 h-3">
                                <path d="M6.28 5.22a.75.75 0 00-1.06 1.06L8.94 10l-3.72 3.72a.75.75 0 101.06 1.06L10 11.06l3.72 3.72a.75.75 0 101.06-1.06L11.06 10l3.72-3.72a.75.75 0 00-1.06-1.06L10 8.94 6.28 5.22z" />
                            </svg>
                        </button>
                    )}
                </>
            )}
        </div>
    );
}
