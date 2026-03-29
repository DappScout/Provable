"use client";
import React from 'react';
import { cn } from "@/lib/utils";
import { StatCard } from './stat-card';

export interface StatData {
  value: number | string;
  label: string;
  trend?: 'up' | 'down' | 'neutral';
}

export interface ProfileStatsProps {
  stats: StatData[];
  className?: string;
}

export function ProfileStats({ stats, className }: ProfileStatsProps) {
  return (
    <div className={cn(
      "grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4",
      className
    )}>
      {stats.map((stat, index) => (
        <StatCard
          key={index}
          value={stat.value}
          label={stat.label}
          trend={stat.trend}
          size="medium"
        />
      ))}
    </div>
  );
}